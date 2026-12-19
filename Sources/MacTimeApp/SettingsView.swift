import SwiftUI
import TimeCore
import CoreImage.CIFilterBuiltins
import AppKit

struct SettingsView: View {
    @ObservedObject var model: AppModel
    private let pages: [(String, String)] = [("概览", "square.grid.2x2"), ("时间规则", "clock"), ("应用限时", "app.badge"), ("提醒与快捷键", "keyboard"), ("消息", "bubble.left.and.bubble.right"), ("Telegram", "paperplane"), ("管理与记录", "lock.shield")]
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 10) {
                    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"), let icon = NSImage(contentsOf: url) {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "hourglass.circle.fill").font(.system(size: 32)).foregroundStyle(.blue)
                    }
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    VStack(alignment: .leading) {
                        Text("时限").font(.title2.bold())
                        Text(version.map { "MacTime · \($0)" } ?? "MacTime").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.bottom, 10)
                ForEach(pages, id: \.0) { title, symbol in
                    Button { model.selectedPage = title } label: {
                        Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(model.selectedPage == title ? Color.blue.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).foregroundStyle(model.selectedPage == title ? .blue : .primary)
                }
                Spacer()
                Label("后台运行 · 菜单栏可查看", systemImage: "moon.zzz").font(.caption).foregroundStyle(.secondary)
                Text(model.status?.configuration.hotKey.label ?? "⌃⌥⌘T").font(.system(.caption, design: .monospaced)).padding(7).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }.padding(22).frame(width: 205).background(Color(nsColor: .controlBackgroundColor))
            Divider()
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.selectedPage).font(.title2.bold())
                        Text(model.preview ? "开发预览 · 无系统级防退出保护" : "本地执行规则，Telegram 远程管理").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.busy { ProgressView().controlSize(.small) }
                    Button { if model.isManager { model.lockManagement() } else { model.showAuthentication = true } } label: {
                        Label(model.isManager ? "锁定设置" : (model.status?.configured == false ? "首次设置" : "管理验证"), systemImage: model.isManager ? "lock.open" : "lock")
                    }
                }.padding(24)
                Divider()
                if model.status == nil {
                    VStack(alignment: .leading, spacing: 18) {
                        Image(systemName: "server.rack").font(.largeTitle).foregroundStyle(.blue)
                        Text("先连接系统后台服务").font(.title2.bold())
                        Text("请先运行 MacTime-Local 安装包，再退出登录并重新登录。无需付费开发者会员；系统服务负责持续计时和保存规则。").foregroundStyle(.secondary)
                        Button("注册后台服务并打开系统设置") { model.installServices() }.buttonStyle(.borderedProminent)
                        Button("打开独立开发预览") { model.launchPreview() }
                        Text("开发构建可运行 Scripts/preview.sh 打开独立预览。预览不会安装系统服务或默认启用限制。").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }.padding(30).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            switch model.selectedPage {
                            case "时间规则": RulesView(model: model)
                            case "应用限时": ApplicationsView(model: model)
                            case "提醒与快捷键": RemindersView(model: model)
                            case "消息": MessagesView(model: model)
                            case "Telegram": TelegramView(model: model)
                            case "管理与记录": ManagementView(model: model)
                            default: OverviewView(model: model)
                            }
                        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !model.message.isEmpty {
                    Divider()
                    HStack(alignment: .top) {
                        Image(systemName: "info.circle").foregroundStyle(.blue)
                        Text(model.message).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button { model.message = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }.padding(14).background(.blue.opacity(0.04))
                }
            }.frame(maxWidth: .infinity)
        }.frame(minWidth: 900, minHeight: 650).background(Color(nsColor: .windowBackgroundColor))
            .sheet(isPresented: $model.showAuthentication) { AuthenticationView(model: model) }
    }
}

struct Card<Content: View>: View {
    let title: String; @ViewBuilder var content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !title.isEmpty { Text(title).font(.headline) }
            content
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
    }
}

struct Metric: View {
    let title: String; let value: String; let detail: String
    var body: some View { Card("") { Text(title).font(.callout).foregroundStyle(.secondary); Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)); Text(detail).font(.caption).foregroundStyle(.secondary) } }
}

struct TodayScheduleCard: View {
    let status: ServiceStatus
    var body: some View {
        let schedule = status.todaySchedule
        Card("今日已保存时段") {
            Text("\(schedule.date) · \(status.configuration.effectiveTimeZone.identifier) · \(schedule.source)")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("允许使用", value: schedule.allowed.isEmpty ? "全天按其他规则执行" : schedule.allowed.map(\.timeRange).joined(separator: "，"))
            LabeledContent("禁止使用", value: schedule.blocked.isEmpty ? "未设置" : schedule.blocked.map(\.timeRange).joined(separator: "，"))
            Text(schedule.status).font(.callout.weight(.semibold))
            if !status.agentHealthy && status.configuration.enabled && !status.state.disabled {
                Text("会话代理离线，无法确认限制界面已执行。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct OverviewView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let s = model.status {
            let day = s.state.days[s.configuration.dayKey(s.now)] ?? UsageDay()
            HStack {
                Metric(title: "今日已用", value: "\(Int(day.used / 60)) 分钟", detail: "按实际使用累计")
                Metric(title: "今日剩余", value: day.dailyRemaining(for: s.configuration.rule(at: s.now)).map { "\(Int(ceil($0 / 60))) 分钟" } ?? "不限", detail: "含今日临时加减")
                Metric(title: "本轮剩余", value: readableDuration(max(0, s.state.cycleWork - s.state.cycleUsed)), detail: "之后休息 \(Int(s.state.cycleRest / 60)) 分钟")
            }
            TodayScheduleCard(status: s)
            if let lease = s.state.allowance, lease.until > s.now {
                Card("临时放行中") {
                    Text("剩余 \(readableDuration(lease.until.timeIntervalSince(s.now)))")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit().foregroundStyle(.blue)
                    HStack {
                        Text("到期时间")
                        Text(lease.until, style: .date)
                        Text(lease.until, style: .time)
                    }.font(.callout)
                    Text("放行范围：整机时间规则" + (lease.remote ? "、远程锁定" : "") + (lease.apps ? "、应用限时" : "；应用限时仍然有效"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text("放行期间继续统计实际用量，不增加每日额度；到期后恢复按规则限制。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let until = s.state.pauseUntil, until > s.now {
                Card("管控暂时暂停") {
                    Text("剩余 \(readableDuration(until.timeIntervalSince(s.now)))").font(.title2).monospacedDigit()
                    HStack { Text("恢复时间"); Text(until, style: .date); Text(until, style: .time) }.font(.callout)
                }
            }
            Card("当前状态") {
                Label(!s.configuration.enabled ? "尚未启用时间管控" : (s.state.disabled ? "持续停用中" : (s.state.pauseUntil != nil ? "暂时暂停" : "时间规则已启用")), systemImage: "clock.badge.checkmark")
                ForEach(s.evaluation.reasons) { reason in HStack { Text(reason.message); Spacer(); if let seconds = reason.seconds { Text(readableDuration(seconds)).monospacedDigit() } } }
                Text(s.serviceMessage).font(.caption).foregroundStyle(.secondary)
                HStack { Label(s.agentHealthy ? "会话在线" : "会话未确认", systemImage: s.agentHealthy ? "checkmark.circle" : "exclamationmark.circle"); Spacer(); Text("Telegram：\(s.telegramState)") }.font(.caption).foregroundStyle(.secondary)
                if !s.persistenceHealthy { Text("使用记录保存异常，请先检查磁盘。当前不能视为完整保护。").foregroundStyle(.red) }
            }
            if !s.configured { Card("开始使用") { Text("先设置管理密码，再调整规则。首次设置后默认保持未启用，保存并启用前请检查额度。"); Button("设置管理密码") { model.showAuthentication = true }.buttonStyle(.borderedProminent) } }
            Card("主动休息") {
                Button("立即休息") { Task { await model.simple("beginRest") } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!s.configuration.enabled || s.state.disabled || s.state.voluntaryRest == true || s.state.awaitingContinuation == true || model.busy)
                Text("不再使用时点击，立即进入全屏休息界面并停止扣时间，无需管理密码。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ControlButtons(model: model)
            Card("使用方式") {
                Text("按 \(s.configuration.hotKey.label) 随时呼出本窗口。关闭窗口后仍在后台运行，锁定前会按设置提醒。")
                Text("应用限制与整机限制分别计算。加今日额度不会解除远程锁或跳过休息。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ControlButtons: View {
    @ObservedObject var model: AppModel
    @State private var pending: Control?
    private var canReduceTime: Bool {
        guard let s = model.status else { return false }
        let day = s.state.days[s.configuration.dayKey(s.now)] ?? UsageDay()
        return (day.dailyLimit(for: s.configuration.rule(at: s.now)) ?? 0) > 0
    }
    private var confirmationMessage: String {
        if case .reduceTime(let seconds) = pending {
            return "今日总额度最多减少 \(readableDuration(seconds))，最低为零。实际已用时间保留。"
        }
        return "操作会改变当前限制。放行整机包含每日额度、时段、强制休息及当前远程锁，应用额度仍保留；实际用量继续累计。"
    }
    var body: some View {
        Card("快捷操作") {
            HStack {
                Button("今日加 15 分钟") { Task { await model.control(.addTime(900)) } }
                Button("今日加 30 分钟") { Task { await model.control(.addTime(1800)) } }
            }
            HStack {
                Button("今日减 15 分钟") { pending = .reduceTime(900) }.disabled(!canReduceTime)
                Button("今日减 30 分钟") { pending = .reduceTime(1800) }.disabled(!canReduceTime)
                Button("放行整机 30 分钟") { pending = .allow(1800, apps: false, remote: true) }
            }
            HStack {
                Button("锁定 30 分钟") { pending = .lock(seconds: 1800) }
                Button("跳过本次休息") { pending = .skipBreak }
                Button("解除远程锁") { Task { await model.control(.unlock) } }
            }
            HStack {
                Button("暂停全部限制 30 分钟") { pending = .pause(1800) }
                Button("恢复管控") { Task { await model.control(.resume) } }
            }
        }.disabled(!model.isManager || model.busy)
            .confirmationDialog(pending.map(TimeEngine.controlName) ?? "确认操作", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button("确认执行") { if let action = pending { Task { await model.control(action) } }; pending = nil }
                Button("取消", role: .cancel) { pending = nil }
            } message: { Text(confirmationMessage) }
    }
}

struct DayRuleEditor: View {
    let title: String
    @Binding var rule: DayRule
    var body: some View {
        Card(title) {
            Toggle("不限每日总额度", isOn: Binding(get: { rule.dailyMinutes == nil }, set: { rule.dailyMinutes = $0 ? nil : 120 }))
            if rule.dailyMinutes != nil { HStack { Text("每日总量"); TextField("分钟", value: Binding(get: { rule.dailyMinutes ?? 0 }, set: { rule.dailyMinutes = $0 }), format: .number).frame(width: 80); Text("分钟（0 表示禁止使用）").foregroundStyle(.secondary) } }
            HStack {
                Text("每使用"); TextField("分钟", value: $rule.workMinutes, format: .number).frame(width: 65)
                Text("分钟，连续休息"); TextField("分钟", value: $rule.restMinutes, format: .number).frame(width: 65); Text("分钟")
            }
            Text("允许使用时段").font(.headline)
            ForEach($rule.windows) { $window in
                HStack {
                    TimeMinuteField(label: "开始", minute: $window.start); Text("—"); TimeMinuteField(label: "结束", minute: $window.end)
                    Button(role: .destructive) { rule.windows.removeAll { $0.id == window.id } } label: { Image(systemName: "minus.circle") }
                }
            }
            Button("添加允许使用时段") { rule.windows.append(WindowRule()) }
            Text(rule.windows.isEmpty ? "未设置时段，全天按额度与休息规则执行。" : "仅在列出的时段允许使用。跨午夜请拆成两段。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("禁止使用时段").font(.headline)
            ForEach(rule.blockedWindows ?? []) { window in
                HStack {
                    TimeMinuteField(label: "开始", minute: blockedMinute(window.id, start: true))
                    Text("—")
                    TimeMinuteField(label: "结束", minute: blockedMinute(window.id, start: false))
                    Button(role: .destructive) { rule.blockedWindows?.removeAll { $0.id == window.id } } label: { Image(systemName: "minus.circle") }
                }
            }
            Button("添加禁止使用时段") {
                var windows = rule.blockedWindows ?? []
                windows.append(WindowRule(start: 22 * 60, end: 24 * 60))
                rule.blockedWindows = windows
            }
            Text("禁止时段优先于允许时段；其他时间仍受每日额度和休息规则限制。跨午夜请拆成两段，如 22:00–24:00 和 00:00–07:00。保存并生效后执行。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func blockedMinute(_ id: UUID, start: Bool) -> Binding<Int> {
        Binding(get: {
            guard let window = rule.blockedWindows?.first(where: { $0.id == id }) else { return 0 }
            return start ? window.start : window.end
        }, set: { value in
            guard let index = rule.blockedWindows?.firstIndex(where: { $0.id == id }) else { return }
            if start { rule.blockedWindows?[index].start = value }
            else { rule.blockedWindows?[index].end = value }
        })
    }
}
struct TimeMinuteField: View {
    let label: String; @Binding var minute: Int
    var body: some View {
        HStack(spacing: 4) {
            Text(label)
            TextField("时", value: Binding(get: { minute / 60 }, set: { minute = $0 * 60 + minute % 60 }), format: .number).frame(width: 36)
            Text(":")
            TextField("分", value: Binding(get: { minute % 60 }, set: { minute = (minute / 60) * 60 + $0 }), format: .number).frame(width: 36)
        }
    }
}
struct RulesView: View {
    @ObservedObject var model: AppModel
    @State private var date = Date()
    @State private var importing = false
    var body: some View {
        Group {
            if let status = model.status { TodayScheduleCard(status: status) }
            Card("运行与统计") {
                Toggle("启用时间管控（保存后生效）", isOn: $model.draft.enabled)
                HStack { Text("设备名称"); TextField("我的 Mac", text: $model.draft.deviceName) }
                HStack { Text("规则时区"); Text("跟随系统（\(TimeZone.autoupdatingCurrent.identifier)）").foregroundStyle(.secondary) }
                Text("屏幕解锁期间持续计时，包括观看视频。锁屏、睡眠或点击“立即休息”后停止扣时间。休息完成后，点击“继续使用”才开始下一轮。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DayRuleEditor(title: "工作日 · 周一至周五", rule: $model.draft.weekday)
            DayRuleEditor(title: "休息日 · 周六、周日", rule: $model.draft.weekend)
            Card("节假日、调休与指定日期") {
                HStack {
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    Button("按休息日添加") { addDate(model.draft.weekend, title: "节假日") }
                    Button("按工作日添加") { addDate(model.draft.weekday, title: "调休") }
                }
                Button("导入日期规则 JSON…") { importing = true }
                Text("首版使用本地日期规则，自动节假日同步尚未接入。日期覆盖优先于每周配置。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach($model.draft.dates) { $item in
                VStack(alignment: .leading) {
                    DayRuleEditor(title: "\(item.id) · \(item.title)", rule: $item.rule)
                    Button("删除此日期", role: .destructive) { model.draft.dates.removeAll { $0.id == item.id } }.padding(.leading)
                }
            }
            Card("未来 14 天预览") {
                ForEach(0..<14, id: \.self) { offset in
                    let d = model.draft.calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
                    let r = model.draft.rule(at: d)
                    HStack { Text(model.draft.dayKey(d)); Spacer(); Text(r.dailyMinutes.map { "\($0) 分钟" } ?? "不限"); Text("每 \(r.workMinutes) / 休 \(r.restMinutes)").foregroundStyle(.secondary) }.font(.callout)
                }
            }
            SaveButton(model: model)
        }.disabled(!model.isManager || model.busy)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url); guard data.count < 500_000 else { throw CoreError.invalid("文件过大") }
                    let dates = try JSONDecoder().decode([DateRule].self, from: data)
                    let existing = Set(model.draft.dates.map(\.id))
                    guard !dates.contains(where: { existing.contains($0.id) }) else { throw CoreError.invalid("存在重复日期，请先移除冲突日期再导入") }
                    var draft = model.draft; draft.dates += dates; try draft.validate(); model.draft = draft
                } catch { model.message = error.localizedDescription }
            }
    }
    private func addDate(_ rule: DayRule, title: String) {
        let key = model.draft.dayKey(date)
        guard !model.draft.dates.contains(where: { $0.id == key }) else { model.message = "该日期已存在，请直接修改"; return }
        model.draft.dates.append(DateRule(id: key, title: title, rule: rule))
    }
}

struct SaveButton: View {
    @ObservedObject var model: AppModel
    @State private var confirming = false
    @State private var confirmingReload = false
    var body: some View {
        Group {
            if model.settingsChangedExternally {
                Text("规则已在其他地方更新。请载入当前设置后再编辑。").foregroundStyle(.secondary)
                Button("载入当前设置…") { confirmingReload = true }
                    .confirmationDialog("载入当前设置？", isPresented: $confirmingReload) {
                        Button("放弃本机未保存的修改并载入", role: .destructive) { model.reloadSettings() }
                    }
            } else {
                Button("保存设置") { confirming = true }.buttonStyle(.borderedProminent)
                    .confirmationDialog("确认保存规则？", isPresented: $confirming) {
                        Button("保存并生效") { Task { await model.saveConfiguration() } }
                    } message: { Text("配置可能使当前账户立即受限。当前本轮使用/休息时长保持到下一轮。启用前请确认管理密码、快捷键和恢复入口可用。") }
            }
        }.disabled(!model.isManager || model.busy)
    }
}

struct ApplicationsView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Group {
            Card("应用限时") {
                Text("仅累计前台使用时间。单独额度或共享组任一耗尽即限制；后台下载不计入。").foregroundStyle(.secondary)
                Button("选择应用…") { model.addApplication() }
            }
            ForEach($model.draft.apps) { $app in
                Card(app.name) {
                    Toggle("不设单独额度", isOn: Binding(get: { app.minutes == nil }, set: { app.minutes = $0 ? nil : 30 }))
                    if app.minutes != nil { HStack { Text("每日"); TextField("分钟", value: Binding(get: { app.minutes ?? 0 }, set: { app.minutes = $0 }), format: .number).frame(width: 70); Text("分钟") } }
                    Picker("共享组", selection: Binding(get: { app.groupID ?? "" }, set: { app.groupID = $0.isEmpty ? nil : $0 })) {
                        Text("不加入").tag("")
                        ForEach(model.draft.groups) { group in Text(group.name).tag(group.id) }
                    }
                    if let used = model.status?.state.days[model.draft.dayKey(Date())]?.apps[app.id] { Text("今日已用 \(readableDuration(used))").font(.caption).foregroundStyle(.secondary) }
                    Button("移除应用", role: .destructive) { model.draft.apps.removeAll { $0.id == app.id } }
                }
            }
            Card("共享额度组") {
                ForEach($model.draft.groups) { $group in
                    HStack {
                        TextField("分组名称", text: $group.name); TextField("分钟", value: $group.minutes, format: .number).frame(width: 65); Text("分钟/日")
                        Button(role: .destructive) {
                            for i in model.draft.apps.indices where model.draft.apps[i].groupID == group.id { model.draft.apps[i].groupID = nil }
                            model.draft.groups.removeAll { $0.id == group.id }
                        } label: { Image(systemName: "minus.circle") }
                    }
                }
                Button("添加游戏组") { model.draft.groups.append(GroupRule()) }
            }
            SaveButton(model: model)
        }.disabled(!model.isManager || model.busy)
    }
}

struct RemindersView: View {
    @ObservedObject var model: AppModel
    @State private var minutes = ""
    private var savedMinutes: String {
        (model.status?.configuration.reminderMinutes ?? []).map(String.init).joined(separator: ",")
    }
    var body: some View {
        Card("锁定前提醒") {
            Text("提前几分钟提醒（英文逗号分隔）")
            TextField("5,3,1", text: $minutes)
                .onAppear { minutes = savedMinutes }
                .onChange(of: savedMinutes) { oldValue, newValue in
                    if minutes == oldValue { minutes = newValue }
                }
            Text("当前生效的提醒时间：\(savedMinutes) 分钟").font(.caption).foregroundStyle(.secondary)
            Button("保存并应用提醒时间") {
                let parts = minutes.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let values = parts.compactMap(Int.init)
                guard !values.isEmpty, values.count == parts.count, values.allSatisfy({ (1...1440).contains($0) }) else { model.message = "请输入正整数分钟，以英文逗号分隔"; return }
                let normalized = Array(Set(values)).sorted(by: >)
                Task {
                    if await model.saveReminderMinutes(normalized) {
                        minutes = normalized.map(String.init).joined(separator: ",")
                    }
                }
            }
            Toggle("提醒声音（约 3 秒）", isOn: $model.draft.sound)
            Button("预览提醒（不锁定）") { model.previewNotice() }
        }.disabled(!model.isManager || model.busy)
        Card("呼出设置的全局快捷键") {
            Text(model.draft.hotKey.label).font(.system(.title, design: .monospaced))
            HStack { Button("录制新快捷键") { model.recordingKey = true }; Button("恢复默认") { model.draft.hotKey = HotKey() } }
            Text("需包含 Command 或 Control。保存时检测冲突；关闭窗口后仍然有效。忘记时可再次打开应用找回。").font(.caption).foregroundStyle(.secondary)
        }.disabled(!model.isManager)
        SaveButton(model: model)
            .sheet(isPresented: $model.recordingKey) {
                VStack(spacing: 20) {
                    Text("按下新的快捷键").font(.title2)
                    Text(model.draft.hotKey.label).font(.largeTitle.monospaced())
                    HotKeyRecorder(value: $model.draft.hotKey).frame(width: 280, height: 40)
                    Button("完成，稍后保存") { model.recordingKey = false }
                }.padding(30)
            }
    }
}

struct MessagesView: View {
    @ObservedObject var model: AppModel
    @State private var draft = ""
    var body: some View {
        if let admin = model.status?.remoteAdmin {
            Card("发消息到 Telegram") {
                Text("收件人：\(admin.name)").font(.callout).foregroundStyle(.secondary)
                TextField("输入文字消息", text: $draft, axis: .vertical)
                    .lineLimit(3...8)
                    .disabled(model.busy)
                Button("发送消息") {
                    Task { if await model.sendTelegramMessage(draft) { draft = "" } }
                }.buttonStyle(.borderedProminent)
                    .disabled(model.busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 1000)
            }
            Card("来自 Telegram") {
                if let notes = model.status?.telegramNotes, !notes.isEmpty {
                    ForEach(notes.reversed()) { note in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.receivedAt, format: .dateTime.month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                            Text(note.text).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text("还没有消息。在已绑定的 Telegram 私聊里发送文字即可。").foregroundStyle(.secondary)
                }
            }
        } else {
            Card("Telegram 消息") {
                Text("绑定 Telegram 后即可收发文字消息。")
                Button("打开 Telegram 设置") { model.selectedPage = "Telegram" }
            }
        }
    }
}

struct TelegramView: View {
    @ObservedObject var model: AppModel
    @State private var token = ""
    @State private var dedicated = false
    @State private var unbinding = false
    var body: some View {
        Card("1 · 创建专用机器人") {
            Text("在手机打开官方 BotFather，发送 /newbot，按提示创建机器人，将返回的 Bot Token 粘贴到下方。无需 api_id、api_hash 或 Telegram 登录验证码。")
            Link("打开官方 BotFather ↗", destination: URL(string: "https://t.me/BotFather")!)
        }
        Card("2 · 验证 Token") {
            SecureField("粘贴 Bot Token", text: $token)
            Toggle("确认这是本机专用机器人，没有其他服务使用", isOn: $dedicated)
            HStack {
                Button("验证并保存 Token") { Task { if await model.setupTelegram(token: token, dedicated: dedicated) { token = "" } } }.disabled(token.isEmpty || !dedicated)
                if let bot = model.status?.botUsername { Text("@\(bot)").foregroundStyle(.secondary) }
            }
            Text("连接状态：\(model.status?.telegramState ?? "未连接")").font(.caption)
        }.disabled(!model.isManager || model.busy)
        Card("后台网络") {
            Picker("连接方式", selection: $model.draft.proxy.mode) { Text("系统代理").tag("system"); Text("直接连接").tag("direct"); Text("HTTP 代理").tag("http") }
            if model.draft.proxy.mode == "http" { HStack { TextField("代理主机", text: $model.draft.proxy.host); TextField("端口", value: $model.draft.proxy.port, format: .number).frame(width: 80) } }
            Text("先保存代理再验证 Token。代理软件退出后，远程控制可能断开；本地规则继续执行。").font(.caption).foregroundStyle(.secondary)
            SaveButton(model: model)
        }.disabled(!model.isManager || model.busy)
        Card("3 · 手机扫码，Mac 确认") {
            if let admin = model.status?.remoteAdmin {
                Label("已绑定：\(admin.name)", systemImage: "checkmark.shield")
                Text("数字身份：\(String(admin.userID))").font(.caption).foregroundStyle(.secondary)
                Text("在手机发送 /status，测试双向通信。")
                Button("解除绑定…", role: .destructive) { unbinding = true }
            } else {
                Button("生成 5 分钟绑定二维码") { Task { await model.bindingStart() } }
                if let url = model.status?.bindingURL {
                    HStack(alignment: .top, spacing: 20) {
                        if let image = qr(url) { Image(nsImage: image).interpolation(.none).resizable().frame(width: 170, height: 170) }
                        VStack(alignment: .leading, spacing: 12) { Text("手机扫码后点击 Start，再核对两端短码。"); Link("打开机器人绑定链接", destination: URL(string: url)!); Text("二维码不含 Token；过期后请重新生成。").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let candidate = model.status?.candidate {
                    Text("候选管理者：\(candidate.admin.name) · \(String(candidate.admin.userID))")
                    Text(candidate.shortCode).font(.largeTitle.monospaced())
                    Button("短码一致，确认绑定") { Task { await model.bindingConfirm(candidate.admin.userID) } }.buttonStyle(.borderedProminent)
                }
            }
        }.disabled(!model.isManager || model.busy)
            .confirmationDialog("确认解绑？", isPresented: $unbinding) { Button("解绑 Telegram", role: .destructive) { Task { await model.simple("unbind") } } } message: { Text("本地规则与远程锁会保留。解绑后请使用管理密码处理剩余限制。") }
    }
    private func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}

struct ManagementView: View {
    @ObservedObject var model: AppModel
    @State private var disabling = false
    @State private var newPassword = ""
    var body: some View {
        Card("后台与维护") {
            Text(model.status?.serviceMessage ?? "未连接")
            Button("注册后台服务 / 检查系统授权") { model.installServices() }
            Text("关闭窗口不停止管控。持续停用仍保留后台连接，可以用 Telegram 恢复；真正停止服务会失去远程恢复能力。").font(.caption).foregroundStyle(.secondary)
            Button("持续停用管控…", role: .destructive) { disabling = true }.disabled(!model.isManager)
        }.confirmationDialog("持续停用后不会自动恢复", isPresented: $disabling) { Button("确认持续停用", role: .destructive) { Task { await model.control(.disable) } } }
        Card("管理员恢复密码") {
            SecureField("新密码（至少 10 字符）", text: $newPassword)
            Button("通过系统管理员授权重设") { Task { await model.resetPassword(newPassword); newPassword = "" } }.disabled(newPassword.count < 10)
            Text("开发预览使用独立数据。正式模式必须经过 macOS 管理员验证。").font(.caption).foregroundStyle(.secondary)
        }
        Card("最近用量") {
            ForEach((model.status?.state.days.keys.sorted().reversed().prefix(7)).map(Array.init) ?? [], id: \.self) { key in
                HStack { Text(key); Spacer(); Text(readableDuration(model.status?.state.days[key]?.used ?? 0)) }
            }
        }
        Card("最近管理记录") {
            ForEach(Array(model.status?.state.events.suffix(30).reversed() ?? [])) { event in
                HStack(alignment: .top) { Text(event.date, style: .time).font(.caption).foregroundStyle(.secondary); Text(event.text).font(.callout) }
            }
        }
    }
}

struct AuthenticationView: View {
    @ObservedObject var model: AppModel
    @State private var password = ""
    @State private var confirmation = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "lock.shield.fill").font(.largeTitle).foregroundStyle(.blue)
            Text(model.status?.configured == true ? "管理验证" : "设置管理密码").font(.title2.bold())
            Text(model.status?.configured == true ? "查看状态无需密码，修改规则和解除限制需要管理授权。" : "请在受控账户完成首次设置。当前账户：\(NSUserName())。建议使用标准账户。密码至少 10 个字符，与系统登录密码分开保管。")
                .font(.callout).foregroundStyle(.secondary)
            SecureField("管理密码", text: $password).onSubmit { submit() }
            if model.status?.configured != true { SecureField("再次输入", text: $confirmation) }
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundStyle(.secondary) }
            HStack { Button("取消") { model.showAuthentication = false }; Spacer(); Button(model.busy ? "验证中…" : "确认") { submit() }.buttonStyle(.borderedProminent).disabled(model.busy || password.isEmpty) }
        }.padding(30).frame(width: 410)
    }
    private func submit() { Task { if await model.authenticate(password: password, confirmation: confirmation) { password = ""; confirmation = "" } } }
}
