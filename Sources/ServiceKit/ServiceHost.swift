import Foundation
import SystemConfiguration
import TimeCore
import Darwin

// All mutable state is confined to queue. Async network work re-enters it before reading state.
public final class ServiceHost: @unchecked Sendable {
    let queue = DispatchQueue(label: "com.leo.mactime.state")
    private let store: StateStore
    private let vault: TokenVault
    private var snapshot: Snapshot
    public let preview: Bool
    private var timer: DispatchSourceTimer?
    private var lastDate = Date()
    private var lastAwake = SystemClock.awake
    private var lastContinuous = SystemClock.continuous
    private var observation = Observation()
    private var observedAt = Date.distantPast
    private var restrictionVisible = false
    private var savedTicks = 0
    private var persistenceHealthy = true
    private var fault = ""
    private var telegramState = "未绑定"
    private var sessions: [String: (peer: String, uid: UInt32, until: Date, issued: Date)] = [:]
    private var attempts: [UInt32: (failures: Int, next: Date)] = [:]
    private var api: TelegramAPI?
    private var pollTask: Task<Void, Never>?
    private var pollGeneration = UUID().uuidString
    private var bindingNonce: String?
    private var bindingUntil = Date.distantPast
    private var candidate: BindingCandidate?
    private var pending: [String: PendingRemoteAction] = [:]
    private var durationSelection: RemoteDurationSelection?
    private var ruleMenu: RemoteRuleMenu?
    private var lastRequest = Date.distantPast
    private var lastTelegramSend = Date.distantPast

    public convenience init(preview: Bool, directory: URL? = nil) throws {
        try self.init(preview: preview, directory: directory, telegramAPI: nil)
    }
    init(preview: Bool, directory: URL?, telegramAPI: TelegramAPI?) throws {
        self.preview = preview; vault = TokenVault(preview: preview); api = telegramAPI
        let path = directory ?? (preview
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacTime-Preview")
            : URL(fileURLWithPath: "/Library/Application Support/MacTime"))
        store = try StateStore(directory: path, requireRoot: !preview)
        snapshot = try store.load()
        snapshot.configuration.followsSystemTimeZone = true
        if snapshot.password == nil { snapshot.configuration.targetUID = getuid() >= 501 ? getuid() : 501 }
        lastDate = max(Date(), snapshot.savedAt)
    }
    deinit { timer?.cancel(); pollTask?.cancel() }
    public func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1)
            t.setEventHandler { [weak self] in self?.tick() }; timer = t; t.resume()
            do {
                if let token = try vault.read() { startPolling(token: token) }
                else if snapshot.remoteAdmin != nil { telegramState = "绑定已保留，请重新保存 Token 恢复连接，无需扫码" }
            }
            catch { telegramState = "绑定记录保留；密钥读取失败，请重新保存 Token 恢复连接。" + error.localizedDescription }
        }
    }
    public func request(_ data: Data, peer: String, uid: UInt32, reply: @escaping (Data) -> Void) {
        queue.async { [self] in
            do {
                guard data.count <= 1_000_000 else { throw CoreError.invalid("请求过大") }
                let r = try JSONDecoder().decode(Request.self, from: data)
                if r.operation == "telegramSetup" { try requireSession(r, peer: peer, uid: uid, fresh: true); setupTelegram(r, peer: peer, uid: uid, reply: reply); return }
                if r.operation == "sendTelegramMessage" {
                    if uid != snapshot.configuration.targetUID { try requireSession(r, peer: peer, uid: uid) }
                    try sendTelegramMessage(r.messageText, reply: reply)
                    return
                }
                let response = try handle(r, peer: peer, uid: uid)
                reply(Self.encode(response))
            } catch { reply(Self.encode(Response(ok: false, message: error.localizedDescription))) }
        }
    }
    public static func encode(_ response: Response) -> Data { (try? JSONEncoder().encode(response)) ?? Data() }
    private var now: Date { lastDate }
    private func mutate(_ operation: (inout Snapshot) throws -> Void) throws {
        let old = snapshot
        do {
            try operation(&snapshot); snapshot.savedAt = now
            try store.save(snapshot); persistenceHealthy = true
        } catch { snapshot = old; persistenceHealthy = false; throw error }
    }
    private func requireSession(_ request: Request, peer: String, uid: UInt32, fresh: Bool = false, extend: Bool = true) throws {
        guard let key = request.session, var session = sessions[key], session.peer == peer, session.uid == uid,
              session.until > now, !fresh || now.timeIntervalSince(session.issued) < 60 else { throw CoreError.invalid("请重新输入管理密码") }
        if extend { session.until = now.addingTimeInterval(300); sessions[key] = session }
    }
    private func status(management: Bool = false) -> ServiceStatus {
        let engine = TimeEngine(configuration: snapshot.configuration, state: snapshot.state)
        let healthy = now.timeIntervalSince(observedAt) < 4
        return ServiceStatus(configured: snapshot.password != nil, configuration: snapshot.configuration, state: snapshot.state,
            evaluation: engine.evaluate(at: now), now: now, preview: preview,
            serviceMessage: fault.isEmpty ? (preview ? "本地开发预览：没有系统级防退出保护" : "系统服务已连接；整机限制为基础界面，严格防绕过尚未验收") : fault,
            telegramState: telegramState, botUsername: snapshot.botUsername, remoteAdmin: snapshot.remoteAdmin,
            bindingURL: management && bindingUntil > now ? bindingNonce.map { "https://t.me/\(snapshot.botUsername ?? "")?start=\($0)" } : nil,
            candidate: management && bindingUntil > now ? candidate : nil,
            agentHealthy: healthy, restrictionVisible: healthy && restrictionVisible, persistenceHealthy: persistenceHealthy,
            managementAuthorized: management, telegramNotes: snapshot.telegramNotes)
    }
    private func handle(_ r: Request, peer: String, uid: UInt32) throws -> Response {
        switch r.operation {
        case "status":
            guard snapshot.password == nil || uid == snapshot.configuration.targetUID || (try? requireSession(r, peer: peer, uid: uid, extend: false)) != nil else { throw CoreError.invalid("此账户不是受控账户，请先管理验证") }
            let manager = (try? requireSession(r, peer: peer, uid: uid, extend: false)) != nil
            return Response(status: status(management: manager))
        case "observe":
            guard uid == snapshot.configuration.targetUID else { throw CoreError.invalid("不是受控会话") }
            guard let sample = r.observation, sample.idleSeconds.isFinite, sample.idleSeconds >= 0 else { throw CoreError.invalid("无效会话状态") }
            observation = sample; observedAt = now; restrictionVisible = r.enforcementVisible ?? false
            var report = status(management: (try? requireSession(r, peer: peer, uid: uid, extend: false)) != nil)
            report.evaluation.notices = recentNotices; recentNotices.removeAll()
            return Response(status: report)
        case "beginRest":
            guard uid == snapshot.configuration.targetUID else { throw CoreError.invalid("不是受控账户") }
            try mutate { snapshot in
                var engine = TimeEngine(configuration: snapshot.configuration, state: snapshot.state)
                try engine.beginRest(at: now)
                snapshot.state = engine.state
            }
            return Response(message: "已进入主动休息", status: status())
        case "endVoluntaryRest":
            guard uid == snapshot.configuration.targetUID else { throw CoreError.invalid("不是受控账户") }
            try mutate { snapshot in
                var engine = TimeEngine(configuration: snapshot.configuration, state: snapshot.state)
                engine.endVoluntaryRest()
                snapshot.state = engine.state
            }
            return Response(message: "主动休息已结束，已用时间保留；其他限制仍然有效", status: status())
        case "continueUse":
            guard uid == snapshot.configuration.targetUID else { throw CoreError.invalid("不是受控账户") }
            try mutate { snapshot in
                var engine = TimeEngine(configuration: snapshot.configuration, state: snapshot.state)
                try engine.continueUse(at: now)
                snapshot.state = engine.state
            }
            return Response(message: "已开始新一轮使用", status: status())
        case "requestTime":
            guard uid == snapshot.configuration.targetUID else { throw CoreError.invalid("不是受控账户") }
            try requestTime()
            return Response(message: "申请已提交后台发送，请等待管理员回复；网络送达状态尚未确认")
        case "setup":
            guard snapshot.password == nil else { throw CoreError.invalid("首次设置已完成，请取消后使用管理密码登录") }
            guard preview || SystemAuthorization.verify(r.authorization) else { throw CoreError.invalid("系统管理员授权未通过后台验证，请重试；若持续失败，请保留此提示") }
            guard let password = r.password, var config = r.configuration else { throw CoreError.invalid("缺少首次配置") }
            try config.validate(); config.enabled = false
            let record = try Secrets.password(password)
            try mutate { $0.password = record; $0.configuration = config; $0.state.log("首次设置完成，管控尚未启用", at: now) }
            fallthrough
        case "login":
            if let attempt = attempts[uid], attempt.next > now { throw CoreError.invalid("密码尝试过于频繁，请稍后重试") }
            guard let record = snapshot.password, Secrets.verify(r.password ?? "", record: record) else {
                let failures = (attempts[uid]?.failures ?? 0) + 1
                attempts[uid] = (failures, now.addingTimeInterval(min(60, pow(2, Double(min(failures, 6))))))
                throw CoreError.invalid("管理密码不正确")
            }
            attempts[uid] = nil
            let token = try Secrets.nonce(); sessions[token] = (peer, uid, now.addingTimeInterval(300), now)
            return Response(status: status(management: true), session: token)
        case "logout": if let s = r.session { sessions.removeValue(forKey: s) }; return Response()
        case "resetPassword":
            guard preview || SystemAuthorization.verify(r.authorization), let password = r.password else { throw CoreError.invalid("重设密码需要系统管理员授权") }
            let record = try Secrets.password(password)
            try mutate { $0.password = record; $0.state.log("系统管理员重设管理密码", at: now) }; sessions.removeAll()
            return Response(message: "密码已重设，请重新登录")
        default: try requireSession(r, peer: peer, uid: uid)
        }
        switch r.operation {
        case "configure":
            guard var config = r.configuration else { throw CoreError.invalid("缺少配置") }; try config.validate()
            guard config.targetUID == snapshot.configuration.targetUID else { throw CoreError.invalid("更换受控账户需重新完成安装，目前仅支持首次设置时选择") }
            if let expected = r.expectedConfiguration, expected != snapshot.configuration {
                throw CoreError.invalid("规则已在其他地方更新，请载入当前设置后再保存")
            }
            let proxyChanged = config.proxy != snapshot.configuration.proxy
            config.followsSystemTimeZone = true
            try mutate { installConfiguration(config, in: &$0, audit: "时间规则已更新，本轮使用/休息沿用原设置") }
            if proxyChanged || api == nil {
                do { if let token = try vault.read() { startPolling(token: token) } }
                catch { telegramState = "规则已保存；Telegram 密钥读取失败，请重新保存 Token 恢复连接。" }
            }
        case "configureReminders":
            guard let minutes = r.reminderMinutes else { throw CoreError.invalid("缺少提前提醒时间") }
            var config = snapshot.configuration
            if let expected = r.expectedConfiguration, expected.reminderMinutes != config.reminderMinutes {
                throw CoreError.invalid("提醒时间已在其他地方更新，请核对当前设置后再保存")
            }
            config.reminderMinutes = minutes
            try config.validate()
            try mutate { installConfiguration(config, in: &$0, audit: "提前提醒时间已更新") }
        case "control":
            guard let control = r.control else { throw CoreError.invalid("缺少操作") }
            if case .disable = control { try requireSession(r, peer: peer, uid: uid, fresh: true) }
            try apply(control)
        case "bindingStart":
            guard api != nil, snapshot.remoteAdmin == nil else { throw CoreError.invalid("请先验证 Token；更换管理者需先解绑") }
            bindingNonce = try Secrets.nonce(); bindingUntil = now.addingTimeInterval(300); candidate = nil
        case "bindingConfirm":
            try requireSession(r, peer: peer, uid: uid, fresh: true)
            guard let value = candidate, value.admin.userID == r.candidateID, bindingUntil > now else { throw CoreError.invalid("绑定会话已失效") }
            try mutate { $0.remoteAdmin = value.admin; $0.state.log("已绑定 Telegram 管理者", at: now) }
            candidate = nil; bindingNonce = nil; bindingUntil = .distantPast
            send(value.admin.chatID, "已绑定到 \(snapshot.configuration.deviceName)。发送 /status 查看状态。")
        case "unbind":
            try requireSession(r, peer: peer, uid: uid, fresh: true)
            try vault.delete(); pollTask?.cancel(); api = nil; telegramState = "未绑定"; pollGeneration = UUID().uuidString
            try mutate {
                $0.remoteAdmin = nil; $0.botUsername = nil; $0.lastUpdateID = 0; $0.telegramNotes = nil
                $0.state.log("Telegram 已解绑，本地规则保留", at: now)
            }
            bindingNonce = nil; candidate = nil; pending.removeAll(); durationSelection = nil; ruleMenu = nil
        default: throw CoreError.invalid("不支持的操作")
        }
        return Response(message: "操作已保存", status: status(management: true))
    }
    private func installConfiguration(_ config: Configuration, in value: inout Snapshot, audit: String) {
        value.configuration = config
        value.state.reminders.removeAll()
        value.state.reminderGeneration = UUID().uuidString
        value.state.log(audit, at: now)
    }
    private func apply(_ control: Control) throws {
        let date = now
        try mutate { value in
            var engine = TimeEngine(configuration: value.configuration, state: value.state)
            try engine.apply(control, at: date); value.configuration = engine.configuration; value.state = engine.state
        }
    }
    private func tick() {
        let awake = SystemClock.awake, continuous = SystemClock.continuous
        let continuousDelta = max(0, continuous - lastContinuous)
        let awakeDelta = max(0, awake - lastAwake)
        let sleepDelta = max(0, continuousDelta - awakeDelta)
        let delta = min(5, awakeDelta); let wall = Date()
        let current: Date
        if abs(wall.timeIntervalSince(lastDate) - continuousDelta) > 120 {
            current = lastDate.addingTimeInterval(continuousDelta); fault = "检测到时钟跳变，按连续时长计时；请管理员检查系统时间"
        } else { current = max(wall, lastDate) }
        var sample = observation; var fresh = current.timeIntervalSince(observedAt) < 4
        if !preview {
            var consoleUID: uid_t = 0
            _ = SCDynamicStoreCopyConsoleUser(nil, &consoleUID, nil)
            if consoleUID != snapshot.configuration.targetUID { sample = Observation(resting: true); fresh = true }
        }
        var engine = TimeEngine(configuration: snapshot.configuration, state: snapshot.state)
        let start = sleepDelta > 1 ? current.addingTimeInterval(-delta) : lastDate
        let result = engine.advance(from: start, to: current, elapsed: delta, observation: sample, fresh: fresh, verifiedSleep: sleepDelta)
        snapshot.state = engine.state; snapshot.configuration = engine.configuration
        lastDate = current; lastAwake = awake; lastContinuous = continuous
        sessions = sessions.filter { $0.value.until > current }; pending = pending.filter { $0.value.expires > current }
        savedTicks += 1
        if savedTicks >= 5 { do { snapshot.savedAt = current; try store.save(snapshot); persistenceHealthy = true } catch { persistenceHealthy = false }; savedTicks = 0 }
        // Notices are delivered with the next observation/status, not dependent on Telegram.
        if !result.notices.isEmpty { recentNotices.append(contentsOf: result.notices) }
    }
    private var recentNotices: [String] = []

    private func setupTelegram(_ r: Request, peer: String, uid: UInt32, reply: @escaping (Data) -> Void) {
        guard let token = r.token?.trimmingCharacters(in: .whitespacesAndNewlines), token.range(of: "^[0-9]+:[A-Za-z0-9_-]{20,}$", options: .regularExpression) != nil,
              r.dedicatedBot == true else { reply(Self.encode(Response(ok: false, message: "请粘贴有效 Token，并确认这是本机专用机器人"))); return }
        let client = TelegramAPI(token: token, proxy: snapshot.configuration.proxy)
        Task {
            do {
                let bot = try await client.call("getMe", as: BotIdentity.self)
                let webhook = try await client.call("getWebhookInfo", as: WebhookInfo.self)
                guard webhook.url.isEmpty else { throw CoreError.invalid("机器人已配置 webhook。请创建新的专用机器人，避免影响已有服务") }
                self.queue.async { [self] in
                    do {
                        try requireSession(r, peer: peer, uid: uid, fresh: true)
                        // A replacement must identify the same bot unless the previous binding was removed.
                        guard snapshot.remoteAdmin == nil || snapshot.botUsername == bot.username else { throw CoreError.invalid("更换机器人前请先解绑原有管理者") }
                        try vault.write(token)
                        try mutate { $0.botUsername = bot.username }
                        startPolling(token: token)
                        reply(Self.encode(Response(message: snapshot.remoteAdmin == nil ? "Token 已验证。请生成绑定二维码。" : "Token 已保存，已恢复原有绑定，无需重新扫码。", status: status(management: true))))
                    } catch { reply(Self.encode(Response(ok: false, message: error.localizedDescription))) }
                }
            } catch { reply(Self.encode(Response(ok: false, message: error.localizedDescription))) }
        }
    }
    private func startPolling(token: String) {
        pollTask?.cancel(); let generation = UUID().uuidString; pollGeneration = generation
        let client = TelegramAPI(token: token, proxy: snapshot.configuration.proxy); api = client
        telegramState = "连接中"
        let initialOffset = snapshot.lastUpdateID + 1
        pollTask = Task { [weak self] in
            let commands = [("status", "查看当前用量与限制"), ("rules", "查看和修改时间规则"), ("message", "发文字消息给 Mac"), ("lock", "立即锁定或指定时长"), ("lockin", "提前提醒后预约锁定"), ("unlock", "解除远程锁及主动休息，保留时间规则"), ("addtime", "增加今日额度"), ("reducetime", "减少今日额度"), ("allow", "临时放行整机"), ("pause", "暂停全部限制"), ("resume", "恢复管控"), ("help", "查看命令与操作区别")]
            _ = try? await client.call("setMyCommands", ["commands": commands.map { ["command": $0.0, "description": $0.1] }], as: Bool.self)
            var offset = initialOffset; var failures = 0
            while !Task.isCancelled {
                do {
                    let updates = try await client.call("getUpdates", ["offset": offset, "timeout": 25, "allowed_updates": ["message", "callback_query"]], as: [TelegramUpdate].self)
                    guard !Task.isCancelled else { return }; failures = 0
                    self?.queue.async { [weak self] in if self?.pollGeneration == generation { self?.telegramState = "已连接" } }
                    for update in updates {
                        let accepted: Bool = await withCheckedContinuation { continuation in
                            guard let self else { continuation.resume(returning: false); return }
                            self.queue.async {
                                continuation.resume(returning: self.pollGeneration == generation && self.receive(update, reply: self.send))
                            }
                        }
                        if accepted { offset = update.update_id + 1 } else { throw CoreError.invalid("本地记录未保存，暂不确认消息") }
                    }
                } catch {
                    if Task.isCancelled { return }
                    failures += 1
                    self?.queue.async { [weak self] in if self?.pollGeneration == generation { self?.telegramState = error.localizedDescription } }
                    try? await Task.sleep(nanoseconds: UInt64(min(60, pow(2, Double(min(failures, 6))))) * 1_000_000_000)
                }
            }
        }
    }
    private func send(_ chat: Int64, _ text: String, buttons: [[(String, String)]] = []) {
        guard let api else { return }; Task { try? await api.send(chat: chat, text: text, buttons: buttons) }
    }
    private func summary() -> String {
        let s = status(), day = s.state.days[s.configuration.dayKey(s.now)] ?? UsageDay()
        let rule = s.configuration.rule(at: s.now)
        let limit = day.dailyLimit(for: rule).map(readableDuration) ?? "不限"
        let remaining = day.dailyRemaining(for: rule).map(readableDuration) ?? "不限"
        let reasons = s.evaluation.reasons.map(\.message).joined(separator: "；")
        return """
        \(s.configuration.deviceName)
        时区：\(s.configuration.effectiveTimeZone.identifier)
        \(todayScheduleSummary(s.todaySchedule))

        今日已用：\(readableDuration(day.used)) / \(limit)
        今日剩余：\(remaining)
        本轮已用：\(readableDuration(s.state.cycleUsed))
        \(reasons.isEmpty ? "当前无整机限制" : reasons)
        会话代理：\(s.agentHealthy ? "在线" : "离线")，限制界面：\(s.restrictionVisible ? "已显示" : "未确认")
        \(s.preview ? "开发预览，无系统保护" : "基础执行；严格防绕过尚未验收")
        """
    }
    private func todayScheduleSummary(_ schedule: TodaySchedule) -> String {
        """
        今日已保存时段（\(schedule.date) · \(schedule.source)）
        允许使用：\(RemoteTimeRules.windows(schedule.allowed, empty: "全天按其他规则执行"))
        禁止使用：\(RemoteTimeRules.windows(schedule.blocked, empty: "未设置"))
        \(schedule.status)
        """
    }
    private func menu(_ chat: Int64, reply: TelegramReply) {
        reply(chat, summary(), [
            [("查看状态", "/status"), ("时间规则", "/rules"), ("发送消息", "/message")],
            [("增加今日额度…", "/addtime"), ("减少今日额度…", "/reducetime")],
            [("加 30 分钟额度", "/addtime 30m"), ("临时放行…", "/allow")],
            [("锁定…", "/lock"), ("预约锁定…", "/lockin"), ("暂停管控…", "/pause")],
            [("解除远程锁", "/unlock"), ("恢复管控", "/resume")]
        ])
    }
    // Called on the service queue.
    func receive(_ update: TelegramUpdate, reply: TelegramReply) -> Bool {
        func send(_ chat: Int64, _ text: String, buttons: [[(String, String)]] = []) { reply(chat, text, buttons) }
        if update.update_id <= snapshot.lastUpdateID { return true }
        let message = update.message ?? update.callback_query?.message
        let user = update.callback_query?.from ?? message?.from
        guard let message, let user, message.chat.type == "private", message.forward_origin == nil else { return consume(update.update_id) }
        let chat = message.chat.id
        var text = update.callback_query?.data ?? message.text ?? ""
        if let callback = update.callback_query { let client = api; Task { await client?.answer(callback.id) } }
        if text.hasPrefix("/start "), let nonce = bindingNonce, text == "/start \(nonce)", bindingUntil > now,
           snapshot.remoteAdmin == nil, now.timeIntervalSince1970 - message.date <= 120 {
            if let old = candidate, old.admin.userID != user.id { candidate = nil; bindingNonce = nil; bindingUntil = .distantPast; send(chat, "绑定出现多个候选，请在 Mac 重新生成二维码") }
            else {
                let code = String(format: "%06d", Int.random(in: 0...999999))
                candidate = BindingCandidate(admin: RemoteAdmin(userID: user.id, chatID: chat, name: user.first_name), shortCode: code)
                send(chat, "核对码：\(code)。请在 Mac 输入管理密码并确认绑定，完成前无法控制设备。")
            }
            return consume(update.update_id)
        }
        guard let admin = snapshot.remoteAdmin, admin.userID == user.id, admin.chatID == chat else { return consume(update.update_id) }
        func confirm(_ operation: RemoteOperation, message: String) throws -> Bool {
            let id = String(try Secrets.nonce().prefix(24))
            guard consume(update.update_id) else { return false }
            pending[id] = PendingRemoteAction(expires: now.addingTimeInterval(60), userID: user.id,
                                              operation: operation, generation: snapshot.state.reminderGeneration)
            send(chat, message, buttons: [[("确认执行", "confirm:\(id)"), ("取消", "cancel:\(id)")]])
            return true
        }
        func showRules(_ step: RemoteRuleMenu.Step) throws -> Bool {
            let next = RemoteRuleMenu(step: step, configuration: snapshot.configuration, expires: now.addingTimeInterval(300))
            let (message, buttons) = try next.page(now: now)
            guard consume(update.update_id) else { return false }
            durationSelection = nil
            ruleMenu = next
            let body: String
            switch step {
            case .scope:
                let saved = status()
                body = "\(todayScheduleSummary(saved.todaySchedule))\n\n\(message)"
            case .fields(let date) where date == snapshot.configuration.dayKey(now):
                body = "\(message)\n\n\(status().todaySchedule.status)"
            default: body = message
            }
            send(chat, body, buttons: buttons)
            return true
        }
        func confirmRule(_ command: String) throws -> Bool {
            let current = snapshot.configuration
            let edit = try RemoteTimeRules.edit(command, configuration: current, now: now)
            let operation = RemoteOperation.configuration(edit.configuration, expected: current, description: edit.description)
            guard try confirm(operation, message: "请确认修改时间规则。\n\(edit.description)") else { return false }
            ruleMenu = nil
            return true
        }
        do {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("/"), let first = text.split(whereSeparator: \.isWhitespace).first, let at = first.firstIndex(of: "@") {
                text = String(first[..<at]) + text.dropFirst(first.count)
            }
            let parts = text.split(whereSeparator: \.isWhitespace)
            let command = parts.first
            let isCallback = update.callback_query != nil
            let explicitNote = command == "/message" && parts.count > 1
            let reserved = ["confirm:", "cancel:", "rulemenu:", "duration:"].contains { text.hasPrefix($0) }
            let plainNote = !text.isEmpty && !text.hasPrefix("/") && !reserved && ruleMenu?.awaitsText != true && durationSelection == nil
            if !isCallback && (explicitNote || plainNote) {
                let note = try TelegramNoteText.validate(explicitNote ? String(text.dropFirst("/message".count)) : text)
                do {
                    try mutate {
                        $0.telegramNotes = Array((($0.telegramNotes ?? []) + [TelegramNote(text: note, receivedAt: now)]).suffix(30))
                        $0.lastUpdateID = update.update_id
                    }
                } catch { return false }
                send(chat, "消息已存到 Mac，可在 MacTime「消息」查看。")
                return true
            }
            if !isCallback && (now.timeIntervalSince1970 - message.date > 120 || message.date - now.timeIntervalSince1970 > 30) {
                send(chat, "消息已过期，请重新发送。旧操作未执行。")
                return consume(update.update_id)
            }
            if command == "/message", parts.count == 1 {
                guard consume(update.update_id) else { return false }
                durationSelection = nil
                ruleMenu = nil
                send(chat, "直接发送要给 Mac 的文字，或发送 /message 后加上消息内容。")
                return true
            }
            if text == "/cancel" {
                durationSelection = nil
                ruleMenu = nil
                pending.removeAll()
                send(chat, "已取消当前菜单和待确认操作。")
                return consume(update.update_id)
            }
            if text.hasPrefix("cancel:") {
                let id = String(text.dropFirst(7))
                guard update.callback_query != nil, let action = pending[id], action.userID == user.id else {
                    throw CoreError.invalid("这个操作已失效")
                }
                guard consume(update.update_id) else { return false }
                pending.removeValue(forKey: id)
                send(chat, "已取消操作。")
                return true
            }
            if command == "/rules" {
                guard parts.count <= 2 else { throw CoreError.invalid("发送 /rules 打开时间规则菜单。") }
                if parts.count == 1 { return try showRules(.scope) }
                var scope = String(parts[1])
                if case .date(_, let key) = try RemoteTimeRules.Scope(scope, configuration: snapshot.configuration, now: now) {
                    scope = key
                }
                return try showRules(.fields(scope))
            }
            if text.hasPrefix("rulemenu:") || (!isCallback && !text.hasPrefix("/") && ruleMenu?.awaitsText == true) {
                guard let ruleMenu else { throw CoreError.invalid("菜单已过期，请发送 /rules 重新打开。") }
                switch try ruleMenu.resolve(text, callback: isCallback, configuration: snapshot.configuration, now: now) {
                case .show(let step): return try showRules(step)
                case .edit(let command): return try confirmRule(command)
                case .cancel:
                    guard consume(update.update_id) else { return false }
                    self.ruleMenu = nil
                    send(chat, "已取消时间规则修改。")
                    return true
                }
            }
            if text.hasPrefix("/") { ruleMenu = nil }
            if command == "/setrule" || command == "/setreminders" {
                durationSelection = nil
                return try confirmRule(text)
            }
            if RemoteDurationSelection.commands.contains(text) {
                let nonce = UUID().uuidString.lowercased().prefix(12)
                durationSelection = RemoteDurationSelection(command: text, nonce: String(nonce), expires: now.addingTimeInterval(300), generation: snapshot.state.reminderGeneration)
                var buttons = [[("5 分钟", "5m"), ("15 分钟", "15m"), ("30 分钟", "30m")], [("1 小时", "1h"), ("2 小时", "2h")]].map { row in row.map { ($0.0, "duration:\(nonce):\($0.1)") } }
                if text == "/lock" { buttons.append([("持续锁定", "duration:\(nonce):forever")]) }
                buttons.append([("取消", "/cancel")])
                send(chat, "\(text)：请选择时长，或直接回复 30m、2h 等时长（5 分钟内有效）。选择后需要确认的操作仍会请你确认。", buttons: buttons)
                return consume(update.update_id)
            }
            if text.hasPrefix("duration:") || (!text.hasPrefix("/") && !text.hasPrefix("confirm:") && durationSelection != nil) {
                guard let selection = durationSelection else { throw CoreError.invalid("时长按钮已失效，请重新选择命令") }
                text = try selection.resolve(text, now: now, generation: snapshot.state.reminderGeneration)
            } else if text.hasPrefix("/") { durationSelection = nil }
            if text == "/status" || text == "/start" { menu(chat, reply: reply); return consume(update.update_id) }
            if text == "/help" { send(chat, "用量 /status\n查看和修改时间规则 /rules\n发消息给 Mac /message 文字\n锁定 /lock 30m\n指定时间 /lockuntil 2026-11-01 08:00\n预约 /lockin 5m\n取消预约 /cancellock\n解除远程锁及主动休息 /unlock\n增加今日额度 /addtime 30m\n减少今日额度 /reducetime 30m\n临时放行整机并覆盖当前远程锁 /allow 30m\n暂停全部限制 /pause 30m\n跳过休息 /skipbreak\n恢复 /resume\n持续停用 /disable\n临时放行仍累计真实用量，应用额度保留。"); return consume(update.update_id) }
            let operation: RemoteOperation
            var confirmationID: String?
            if text.hasPrefix("confirm:") {
                let id = String(text.dropFirst(8))
                guard update.callback_query != nil, let action = pending[id], action.expires > now, action.userID == user.id,
                      action.generation == snapshot.state.reminderGeneration else { throw CoreError.invalid("确认已过期或规则已变化，请重新操作") }
                operation = action.operation
                confirmationID = id
            } else {
                let (parsed, needsConfirmation) = try RemoteParser.parse(text, configuration: snapshot.configuration, now: now)
                guard let parsed else { send(chat, "无法识别，请发送 /help"); return consume(update.update_id) }
                durationSelection = nil
                if case .reduceTime = parsed {
                    let day = snapshot.configuration.dayKey(now)
                    let rule = snapshot.configuration.rule(at: now)
                    var engine = TimeEngine(configuration: snapshot.configuration, state: snapshot.state)
                    let limit = engine.usage(at: now).dailyLimit(for: rule) ?? 0
                    try engine.apply(parsed, at: now)
                    let updatedLimit = engine.usage(at: now).dailyLimit(for: rule) ?? 0
                    return try confirm(.control(parsed, day: day),
                                       message: "请确认减少 \(day) 的使用额度 \(readableDuration(limit - updatedLimit))。\n总额度：\(readableDuration(limit)) → \(readableDuration(updatedLimit))。\n已用时间保留，额度耗尽后将按现有规则限制。")
                }
                operation = .control(parsed)
                if needsConfirmation {
                    return try confirm(operation, message: "请确认：\(TimeEngine.controlName(parsed))。授权将改变当前限制，期间仍累计实际用量。\n\(summary())")
                }
            }
            var value = snapshot
            let result: String
            var buttons: [[(String, String)]] = []
            switch operation {
            case .control(let control, let day):
                guard day == nil || day == value.configuration.dayKey(now) else { throw CoreError.invalid("已进入新的一天，请重新发起今日额度扣减") }
                var engine = TimeEngine(configuration: value.configuration, state: value.state)
                try engine.apply(control, at: now)
                value.configuration = engine.configuration
                value.state = engine.state
                result = "操作已保存：\(TimeEngine.controlName(control))"
            case .configuration(let config, let expected, let description):
                guard expected == value.configuration else { throw CoreError.invalid("规则已变化，请重新操作") }
                installConfiguration(config, in: &value, audit: "Telegram 更新规则 · " + description.replacingOccurrences(of: "\n", with: " · "))
                result = "时间规则已保存。\n\(description)"
                buttons = [[("继续修改时间规则", "/rules")]]
            }
            value.lastUpdateID = update.update_id
            do { try mutate { $0 = value } }
            catch { return false }
            if let confirmationID { pending.removeValue(forKey: confirmationID) }
            send(chat, "\(result)\n\n\(summary())", buttons: buttons)
            return true
        } catch { send(chat, error.localizedDescription); return consume(update.update_id) }
    }
    private func consume(_ id: Int64) -> Bool { do { try mutate { $0.lastUpdateID = id }; return true } catch { return false } }
    private func sendTelegramMessage(_ text: String?, reply: @escaping (Data) -> Void) throws {
        guard let admin = snapshot.remoteAdmin, let api else { throw CoreError.invalid("Telegram 尚未绑定或连接") }
        let note = try TelegramNoteText.validate(text)
        guard now.timeIntervalSince(lastTelegramSend) >= 2 else { throw CoreError.invalid("发送太频繁，请稍后再试") }
        let deviceName = snapshot.configuration.deviceName
        lastTelegramSend = now
        Task {
            do {
                try await api.send(chat: admin.chatID, text: "\(deviceName) 发来的消息\n\n\(note)")
                reply(Self.encode(Response(message: "消息已发送到 Telegram")))
            } catch {
                reply(Self.encode(Response(ok: false, message: error.localizedDescription)))
            }
        }
    }
    private func requestTime() throws {
        guard let admin = snapshot.remoteAdmin, api != nil else { throw CoreError.invalid("尚未绑定 Telegram") }
        guard telegramState == "已连接" else { throw CoreError.invalid("Telegram 未连接，申请尚未发送，请使用管理密码处理") }
        guard now.timeIntervalSince(lastRequest) >= 300 else { throw CoreError.invalid("申请已发送，请稍候，5 分钟内不重复申请") }
        lastRequest = now
        send(admin.chatID, "使用者申请临时放行 15 分钟。\n\(summary())", buttons: [[("审批放行 15 分钟", "/allow 15m")]])
    }
}

public final class ServiceListener: NSObject, NSXPCListenerDelegate {
    let service: ServiceHost
    public init(service: ServiceHost) { self.service = service }
    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier >= 501 else { return false }
        connection.exportedInterface = NSXPCInterface(with: MacTimeServiceProtocol.self)
        connection.exportedObject = ServiceEndpoint(service: service, uid: connection.effectiveUserIdentifier)
        connection.resume(); return true
    }
}

final class ServiceEndpoint: NSObject, MacTimeServiceProtocol {
    let service: ServiceHost; let uid: UInt32; let peer = UUID().uuidString
    init(service: ServiceHost, uid: UInt32) { self.service = service; self.uid = uid }
    func request(_ data: Data, withReply reply: @escaping (Data) -> Void) { service.request(data, peer: peer, uid: uid, reply: reply) }
}
