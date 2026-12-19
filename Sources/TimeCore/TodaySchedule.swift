import Foundation

public struct TodaySchedule {
    public let date: String
    public let source: String
    public let allowed: [WindowRule]
    public let blocked: [WindowRule]
    public let status: String

    init(configuration: Configuration, state: MachineState, evaluation: Evaluation, now: Date) {
        let resolved = configuration.resolvedRule(at: now)
        date = configuration.dayKey(now)
        allowed = resolved.rule.windows.sorted { $0.start < $1.start }
        blocked = (resolved.rule.blockedWindows ?? []).sorted { $0.start < $1.start }
        switch resolved.source {
        case .date: source = "指定日期规则"
        case .weekly(let day): source = "\(["周日", "周一", "周二", "周三", "周四", "周五", "周六"][day - 1])规则"
        case .weekday: source = "工作日默认规则"
        case .weekend: source = "休息日默认规则"
        }

        let engine = TimeEngine(configuration: configuration, state: state)
        if !configuration.enabled {
            status = "时段规则未执行，时间管控未启用"
        } else if state.disabled {
            status = "时段规则未执行，管控已持续停用"
        } else if engine.restrictionsPaused(at: now) {
            status = "时段规则未执行，管控暂停中"
        } else if engine.activeAllowance(at: now) != nil {
            status = "时段规则暂时跳过，临时放行中"
        } else if evaluation.reasons.contains(where: { $0.id == "blockedWindow" }) {
            status = "时段规则正在执行，当前处于禁止时段"
        } else if evaluation.reasons.contains(where: { $0.id == "window" }) {
            status = "时段规则正在执行，当前不在允许时段"
        } else if allowed.isEmpty && blocked.isEmpty {
            status = "今日未设置时段限制"
        } else {
            status = "时段规则正在执行，当前时段允许使用"
        }
    }
}

extension ServiceStatus {
    public var todaySchedule: TodaySchedule {
        TodaySchedule(configuration: configuration, state: state, evaluation: evaluation, now: now)
    }
}
