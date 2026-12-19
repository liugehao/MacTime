import Foundation

public struct TimeEngine {
    public var configuration: Configuration
    public var state: MachineState
    public init(configuration: Configuration = Configuration(), state: MachineState = MachineState()) {
        self.configuration = configuration; self.state = state
    }
    public func usage(at now: Date) -> UsageDay { state.days[configuration.dayKey(now)] ?? UsageDay() }

    /// The caller supplies trusted elapsed time. After sleep, start marks the start of the awake interval.
    public mutating func advance(from start: Date, to end: Date, elapsed: Double, observation: Observation, fresh: Bool = true,
                                 verifiedSleep: Double = 0) -> Evaluation {
        var allowanceExpiredDuringSleep = false
        let allowanceStart = verifiedSleep > 1 ? start.addingTimeInterval(-verifiedSleep) : start
        let previousAllowance = activeAllowance(at: allowanceStart)?.until.timeIntervalSince(allowanceStart)
        if verifiedSleep > 1 {
            allowanceExpiredDuringSleep = expire(at: end)
            creditVerifiedSystemSleep(verifiedSleep, at: end)
        }
        let previousCountdowns = evaluate(at: start).countdowns
        let allowanceExpired = expire(at: end) || allowanceExpiredDuringSleep
        let allowanceNotice = allowanceExpired
            ? "临时放行已结束。"
            : allowanceReminder(previous: previousAllowance, at: end)
        func withAllowanceNotice(_ evaluation: Evaluation) -> Evaluation {
            var result = evaluation
            if let allowanceNotice { result.notices.append(allowanceNotice) }
            return result
        }
        let delta = max(0, min(elapsed, 10))
        guard configuration.enabled else { return withAllowanceNotice(evaluate(at: end)) }
        if !state.cycleStarted {
            let rule = configuration.rule(at: end)
            state.cycleWork = Double(rule.workMinutes * 60); state.cycleRest = Double(rule.restMinutes * 60)
            state.cycleStarted = true
        }
        // An absent agent cannot earn a break. A verified restriction screen can.
        if state.awaitingContinuation == true { return withAllowanceNotice(evaluate(at: end)) }
        let resting = fresh && observation.resting
        if resting {
            state.restAccumulated += delta
            if state.restAccumulated >= state.cycleRest {
                completeRest(at: end)
            }
        } else {
            state.restAccumulated = 0
            // Unlocked time counts, including video without keyboard or mouse input.
            if delta > 0 {
                state.cycleUsed += delta
                // Split real midnight intervals without applying yesterday's usage to today.
                let boundary = configuration.calendar.startOfDay(for: end)
                if configuration.dayKey(start) != configuration.dayKey(end), start < boundary, end > start {
                    let first = delta * max(0, min(1, boundary.timeIntervalSince(start) / end.timeIntervalSince(start)))
                    record(first, at: start, app: observation.frontmostBundleID)
                    record(delta - first, at: end, app: observation.frontmostBundleID)
                } else { record(delta, at: end, app: observation.frontmostBundleID) }
            }
        }
        var result = evaluate(at: end)
        for (id, remaining) in result.countdowns where id != "allowance" && remaining > 0 {
            for minutes in configuration.reminderMinutes {
                let key = "\(configuration.dayKey(end))|\(state.reminderGeneration)|\(id)|\(minutes)"
                let threshold = Double(minutes * 60)
                // Crossing a threshold, not continuously testing <=, avoids repeated and overdue notices.
                let previous = previousCountdowns[id] ?? remaining
                if remaining < previous && remaining <= threshold && previous >= threshold && !state.reminders.contains(key) {
                    state.reminders.insert(key)
                    let name: String
                    if id.hasPrefix("app:"), let app = configuration.apps.first(where: { "app:\($0.id)" == id }) { name = "\(app.name)使用时间" }
                    else if id.hasPrefix("group:"), let group = configuration.groups.first(where: { "group:\($0.id)" == id }) { name = "\(group.name)共享时间" }
                    else { name = Self.reasonName(id) }
                    result.notices.append("\(name)还剩 \(readableDuration(remaining))，请保存文件。")
                }
            }
        }
        let keep = Set(state.days.keys.sorted().suffix(30)); state.days = state.days.filter { keep.contains($0.key) }
        return withAllowanceNotice(result)
    }

    private mutating func allowanceReminder(previous: Double?, at now: Date) -> String? {
        guard let previous, var lease = activeAllowance(at: now) else { return nil }
        let remaining = lease.until.timeIntervalSince(now)
        guard remaining < previous else { return nil }
        let reminded = lease.remindedMinutes ?? []
        let crossed = configuration.reminderMinutes.filter {
            let threshold = Double($0 * 60)
            return !reminded.contains($0) && previous >= threshold && remaining <= threshold
        }
        guard !crossed.isEmpty else { return nil }
        lease.remindedMinutes = reminded.union(crossed)
        state.allowance = lease
        return "临时放行还剩 \(readableDuration(remaining))，请保存文件。"
    }

    private mutating func record(_ seconds: Double, at date: Date, app: String?) {
        let key = configuration.dayKey(date)
        var day = state.days[key] ?? UsageDay(); day.used += seconds
        if let app { day.apps[app, default: 0] += seconds }
        state.days[key] = day
    }
    private mutating func completeRest(at date: Date) {
        let exhausted = state.voluntaryRest == true || (state.cycleUsed >= state.cycleWork && state.cycleStarted)
        resetCycle(at: date)
        if exhausted { state.awaitingContinuation = true }
    }
    public mutating func beginRest(at date: Date) throws {
        guard configuration.enabled, !state.disabled else { throw CoreError.invalid("请先启用时间管控") }
        guard state.voluntaryRest != true, state.awaitingContinuation != true else { return }
        if !state.cycleStarted {
            let rule = configuration.rule(at: date)
            state.cycleWork = Double(rule.workMinutes * 60); state.cycleRest = Double(rule.restMinutes * 60)
            state.cycleStarted = true
        }
        state.restAccumulated = 0
        state.voluntaryRest = true
    }
    public mutating func endVoluntaryRest() {
        guard state.voluntaryRest == true else { return }
        state.voluntaryRest = nil
        state.restAccumulated = 0
    }
    public mutating func continueUse(at date: Date) throws {
        guard state.awaitingContinuation == true else { throw CoreError.invalid("尚未完成休息") }
        let evaluation = evaluate(at: date)
        guard !evaluation.reasons.contains(where: { $0.id != "continue" }) else { throw CoreError.invalid("其他使用限制仍然有效") }
        state.awaitingContinuation = nil
        resetCycle(at: date)
    }
    private mutating func resetCycle(at date: Date) {
        state.awaitingContinuation = nil
        state.voluntaryRest = nil
        state.cycleUsed = 0; state.restAccumulated = 0
        let rule = configuration.rule(at: date)
        state.cycleWork = Double(rule.workMinutes * 60); state.cycleRest = Double(rule.restMinutes * 60)
        state.reminderGeneration = UUID().uuidString; state.reminders.removeAll()
    }
    /// Only the service's OS monotonic clocks may supply this, never an agent/client timestamp.
    public mutating func creditVerifiedSystemSleep(_ seconds: Double, at date: Date) {
        guard state.awaitingContinuation != true, configuration.enabled, seconds.isFinite, seconds > 0 else { return }
        state.restAccumulated += seconds
        let needed = state.cycleStarted ? state.cycleRest : Double(configuration.rule(at: date).restMinutes * 60)
        if state.restAccumulated >= needed { completeRest(at: date) }
    }
    @discardableResult
    public mutating func expire(at now: Date) -> Bool {
        if let scheduled = state.scheduledLock, scheduled <= now {
            state.scheduledLock = nil; activateLock(until: nil)
            state.log("预约远程锁已开始", at: now)
        }
        if state.remoteLocked, let until = state.remoteUntil, until <= now { state.remoteLocked = false; state.remoteUntil = nil }
        let allowanceExpired = state.allowance.map { $0.until <= now } == true
        if allowanceExpired { state.allowance = nil }
        if let until = state.pauseUntil, until <= now { state.pauseUntil = nil }
        return allowanceExpired
    }
    private mutating func activateLock(until: Date?) {
        state.remoteLocked = true; state.remoteUntil = until
        state.allowance = nil; state.pauseUntil = nil; state.disabled = false
        configuration.enabled = true
    }
    public mutating func apply(_ control: Control, at now: Date) throws {
        func duration(_ seconds: Double) throws {
            guard seconds.isFinite, seconds > 0, seconds <= 7 * 86400 else { throw CoreError.invalid("时长需大于零且不超过 7 天") }
        }
        var audit = "管理操作：\(Self.controlName(control))"
        switch control {
        case .lock(let seconds):
            if let seconds { try duration(seconds) }
            state.scheduledLock = nil; activateLock(until: seconds.map { now.addingTimeInterval($0) })
        case .lockUntil(let date):
            try duration(date.timeIntervalSince(now)); state.scheduledLock = nil; activateLock(until: date)
        case .lockIn(let seconds): try duration(seconds); state.scheduledLock = now.addingTimeInterval(seconds)
        case .cancelScheduled: state.scheduledLock = nil
        case .unlock:
            state.remoteLocked = false; state.remoteUntil = nil; state.scheduledLock = nil
            endVoluntaryRest()
        case .addTime(let seconds):
            try duration(seconds); let key = configuration.dayKey(now)
            var day = state.days[key] ?? UsageDay()
            if let minutes = configuration.rule(at: now).dailyMinutes {
                day.extra = max(day.extra, -Double(minutes * 60))
            }
            day.extra += seconds
            state.days[key] = day
        case .reduceTime(let seconds):
            try duration(seconds)
            var day = usage(at: now)
            guard let limit = day.dailyLimit(for: configuration.rule(at: now)) else {
                throw CoreError.invalid("今日额度为不限，请先设置今日每日额度")
            }
            guard limit > 0 else { throw CoreError.invalid("今日总额度已为零") }
            let reduction = min(seconds, limit)
            day.extra -= reduction
            state.days[configuration.dayKey(now)] = day
            audit = "管理操作：今日额度扣减 \(readableDuration(reduction))"
        case .addApp(let id, let seconds, let group):
            try duration(seconds)
            guard group ? configuration.groups.contains(where: { $0.id == id }) : configuration.apps.contains(where: { $0.id == id }) else { throw CoreError.invalid("找不到应用或分组") }
            let key = configuration.dayKey(now); var day = state.days[key] ?? UsageDay()
            if group { day.groupExtra[id, default: 0] += seconds } else { day.appExtra[id, default: 0] += seconds }
            state.days[key] = day
        case .allow(let seconds, let apps, let remote):
            try duration(seconds)
            endVoluntaryRest()
            state.awaitingContinuation = nil
            state.allowance = Lease(until: now.addingTimeInterval(seconds), apps: apps, remote: remote)
        case .skipBreak: resetCycle(at: now)
        case .pause(let seconds): try duration(seconds); state.pauseUntil = now.addingTimeInterval(seconds)
        case .disable: state.disabled = true; state.pauseUntil = nil
        case .resume: state.disabled = false; state.pauseUntil = nil
        }
        state.reminderGeneration = UUID().uuidString; state.reminders.removeAll()
        state.log(audit, at: now)
    }
    func restrictionsPaused(at now: Date) -> Bool {
        state.pauseUntil.map { $0 > now } == true && state.voluntaryRest != true && state.awaitingContinuation != true
    }
    func activeAllowance(at now: Date) -> Lease? {
        state.allowance.flatMap { $0.until > now ? $0 : nil }
    }
    public func evaluate(at now: Date) -> Evaluation {
        var result = Evaluation()
        let lease = activeAllowance(at: now)
        if let lease { result.countdowns["allowance"] = lease.until.timeIntervalSince(now) }
        guard configuration.enabled else { return result }
        if let date = state.scheduledLock, date > now { result.countdowns["scheduled"] = date.timeIntervalSince(now) }
        guard !state.disabled, !restrictionsPaused(at: now) else { return result }
        if state.remoteLocked && (state.remoteUntil.map { $0 > now } ?? true) && lease?.remote != true {
            result.reasons.append(Restriction("remote", "管理员远程锁定", seconds: state.remoteUntil.map { max(0, $0.timeIntervalSince(now)) }))
        }
        let day = usage(at: now), rule = configuration.rule(at: now)
        if lease == nil {
            if let remaining = day.dailyRemaining(for: rule) {
                result.countdowns["daily"] = remaining
                if remaining == 0 { result.reasons.append(Restriction("daily", "今日电脑使用额度已用完")) }
            }
            let work = state.cycleStarted ? state.cycleWork : Double(rule.workMinutes * 60)
            let rest = state.cycleStarted ? state.cycleRest : Double(rule.restMinutes * 60)
            result.countdowns["cycle"] = max(0, work - state.cycleUsed)
            if state.cycleUsed >= work { result.reasons.append(Restriction("cycle", "需要连续休息", seconds: max(0, rest - state.restAccumulated))) }
            let components = configuration.calendar.dateComponents([.hour, .minute, .second], from: now)
            let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            if (rule.blockedWindows ?? []).contains(where: { $0.contains(minute) }) {
                result.reasons.append(Restriction("blockedWindow", "当前处于禁止使用时段"))
            }
            if let next = (rule.blockedWindows ?? []).filter({ $0.start > minute }).map(\.start).min() {
                result.countdowns["blockedWindow"] = Double((next - minute) * 60 - (components.second ?? 0))
            }
            if !rule.windows.isEmpty {
                if let window = rule.windows.first(where: { $0.contains(minute) }) {
                    result.countdowns["window"] = Double((window.end - minute) * 60 - (components.second ?? 0))
                } else { result.reasons.append(Restriction("window", "当前不在允许使用时段")) }
            }
        }
        if lease?.apps != true {
            for app in configuration.apps {
                var blocked = false
                if let limit = app.minutes {
                    let left = Double(limit * 60) + day.appExtra[app.id, default: 0] - day.apps[app.id, default: 0]
                    result.countdowns["app:\(app.id)"] = max(0, left); blocked = left <= 0
                }
                if let groupID = app.groupID, let group = configuration.groups.first(where: { $0.id == groupID }) {
                    let ids = configuration.apps.filter { $0.groupID == groupID }.map(\.id)
                    let used = ids.reduce(0.0) { $0 + day.apps[$1, default: 0] }
                    let left = Double(group.minutes * 60) + day.groupExtra[groupID, default: 0] - used
                    result.countdowns["group:\(groupID)"] = max(0, left); blocked = blocked || left <= 0
                }
                if blocked { result.blockedApps.append(app.id) }
            }
        }
        if state.voluntaryRest == true { result.reasons.append(Restriction("voluntaryRest", "主动休息中", seconds: max(0, state.cycleRest - state.restAccumulated))) }
        if state.awaitingContinuation == true { result.reasons.append(Restriction("continue", "休息完成，等待继续使用")) }
        return result
    }
    public static func reasonName(_ id: String) -> String {
        switch id { case "daily": return "今日电脑使用时间"; case "cycle": return "本轮使用时间"; case "blockedWindow": return "距离禁止使用时段"; case "window": return "允许使用时段"; case "scheduled": return "预约锁定"; default: return "应用/分组使用时间" }
    }
    public static func controlName(_ c: Control) -> String {
        switch c {
        case .lock, .lockUntil: return "远程锁定"; case .lockIn: return "预约锁定"; case .cancelScheduled: return "取消预约"
        case .unlock: return "解除远程锁"; case .addTime: return "增加今日额度"; case .addApp: return "增加应用额度"
        case .reduceTime: return "减少今日额度"
        case .allow: return "临时放行"; case .skipBreak: return "跳过本次休息"; case .pause: return "暂停管控"
        case .disable: return "持续停用"; case .resume: return "恢复管控"
        }
    }
}
