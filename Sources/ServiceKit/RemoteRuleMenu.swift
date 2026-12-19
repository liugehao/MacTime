import Foundation
import TimeCore

struct RemoteRuleMenu {
    enum Field: String {
        case daily, work, rest, allow, block, reminders

        var label: String {
            switch self {
            case .daily: return "每日额度"
            case .work: return "每轮使用"
            case .rest: return "连续休息"
            case .allow: return "允许时段"
            case .block: return "禁止时段"
            case .reminders: return "全局提醒"
            }
        }

        var choices: [[(String, String)]] {
            switch self {
            case .daily: return [Self.minuteButtons([60, 120, 240]), [("零额度", "0"), ("不限", "unlimited")]]
            case .work: return [Self.minuteButtons([30, 45, 60])]
            case .rest: return [Self.minuteButtons([5, 15, 30])]
            case .allow: return [[("09:00–21:00", "09:00-21:00"), ("清空时段", "clear")]]
            case .block: return [[("22:00–次日 07:00", "00:00-07:00,22:00-24:00"), ("清空时段", "clear")]]
            case .reminders: return [[("提前 5、3、1 分钟", "5,3,1"), ("提前 10、5、1 分钟", "10,5,1")]]
            }
        }

        private static func minuteButtons(_ values: [Int]) -> [(String, String)] {
            values.map { ("\($0) 分钟", String($0)) }
        }

        var inputHint: String {
            switch self {
            case .daily: return "发送分钟数，例如 120（0–1440）。"
            case .work, .rest: return "发送分钟数，例如 30（1–1440）。"
            case .allow, .block:
                return "发送新的完整时段列表，例如 09:00-12:00,14:00-21:00。跨午夜请拆成两段，例如 00:00-07:00,22:00-24:00。"
            case .reminders: return "发送提前提醒的分钟数，用逗号隔开，例如 10,5,1。"
            }
        }
    }

    enum Step {
        case scope, weekdays, date
        case fields(String)
        case value(String, Field)
        case input(String, Field)
    }

    enum Result {
        case show(Step), edit(String), cancel
    }

    let step: Step
    let configuration: Configuration
    let expires: Date
    private let nonce = String(UUID().uuidString.prefix(12))
    private static let week = [("周一", "mon"), ("周二", "tue"), ("周三", "wed"), ("周四", "thu"),
                               ("周五", "fri"), ("周六", "sat"), ("周日", "sun")]

    var awaitsText: Bool {
        switch step {
        case .date, .input: return true
        default: return false
        }
    }

    func page(now: Date) throws -> (String, [[(String, String)]]) {
        let content: (String, [[(String, String)]])
        switch step {
        case .scope:
            content = ("时间规则\n请选择要查看和修改的范围。", [
                [("今天", "today"), ("明天", "tomorrow")],
                [("工作日", "weekday"), ("休息日", "weekend")],
                [("按星期…", "week"), ("指定日期…", "date")],
                [("全局提醒", "reminders")]
            ])
        case .weekdays:
            content = ("请选择每周哪一天。", [Array(Self.week.prefix(4)), Array(Self.week.dropFirst(4)), [("返回", "back")]])
        case .date:
            content = ("请输入日期，例如 \(configuration.dayKey(now))。日期按 Mac 时区计算。", [[("返回", "back")]])
        case .fields(let scope):
            let ruleScope = try RemoteTimeRules.Scope(scope, configuration: configuration, now: now)
            let settings = RemoteTimeRules.settings(for: ruleScope, configuration: configuration)
            var rows: [[(String, String)]] = []
            if case .date = ruleScope {
                rows.append(RemoteTimeRules.Template.allCases.map { ("设为\($0.title)", "use:\($0.rawValue)") })
            }
            rows += [fieldButtons([.daily, .work, .rest]), fieldButtons([.allow, .block]), [("返回", "back")]]
            content = (settings + "\n\n请选择要修改的项目。", rows)
        case .value(_, let field):
            let note: String
            switch field {
            case .allow, .block: note = "\n确认后将替换当前列表。"
            case .reminders: note = "\n" + RemoteTimeRules.reminderSettings(configuration)
            default: note = ""
            }
            content = ("\(field.label)\n请选择预设或输入自定义值。\(note)", field.choices + [[("自定义…", "custom"), ("返回", "back")]])
        case .input(_, let field):
            content = ("\(field.label)\n\(field.inputHint)", [[("返回", "back")]])
        }
        let rows = content.1 + [[("取消", "cancel")]]
        return (content.0, rows.map { row in row.map { ($0.0, "rulemenu:\(nonce):\($0.1)") } })
    }

    func resolve(_ text: String, callback: Bool, configuration current: Configuration, now: Date) throws -> Result {
        let expired = CoreError.invalid("菜单已过期或规则已变化，请发送 /rules 重新打开。")
        guard expires > now, configuration == current else { throw expired }
        let action: String
        if callback {
            let prefix = "rulemenu:\(nonce):"
            guard text.hasPrefix(prefix) else { throw expired }
            action = String(text.dropFirst(prefix.count))
            if action == "cancel" { return .cancel }
        } else {
            guard awaitsText, !text.isEmpty else { throw expired }
            action = text
        }

        switch step {
        case .scope:
            switch action {
            case "week": return .show(.weekdays)
            case "date": return .show(.date)
            case "reminders": return .show(.value("", .reminders))
            case "today", "tomorrow":
                guard case .date(_, let key) = try RemoteTimeRules.Scope(action, configuration: configuration, now: now) else { throw expired }
                return .show(.fields(key))
            case "weekday", "weekend": return .show(.fields(action))
            default: throw expired
            }
        case .weekdays:
            if action == "back" { return .show(.scope) }
            guard Self.week.contains(where: { $0.1 == action }) else { throw expired }
            return .show(.fields(action))
        case .date:
            if callback && action == "back" { return .show(.scope) }
            guard !callback, action.utf8.count == 10, action.utf8.enumerated().allSatisfy({
                ($0.offset == 4 || $0.offset == 7) ? $0.element == 45 : (48...57).contains($0.element)
            }) else { throw CoreError.invalid("请输入 YYYY-MM-DD 格式的日期。") }
            return .show(.fields(action))
        case .fields(let scope):
            if action == "back" {
                return .show(Self.week.contains(where: { $0.1 == scope }) ? .weekdays : .scope)
            }
            if action.hasPrefix("use:"), let template = RemoteTimeRules.Template(rawValue: String(action.dropFirst(4))),
               case .date(_, let key) = try RemoteTimeRules.Scope(scope, configuration: configuration, now: now) {
                return .edit("/setrule \(key) use \(template.rawValue)")
            }
            guard let field = Field(rawValue: action), field != .reminders else { throw expired }
            return .show(.value(scope, field))
        case .value(let scope, let field):
            if action == "back" { return .show(field == .reminders ? .scope : .fields(scope)) }
            if action == "custom" { return .show(.input(scope, field)) }
            guard field.choices.joined().contains(where: { $0.1 == action }) else { throw expired }
            return .edit(command(scope: scope, field: field, value: action))
        case .input(let scope, let field):
            if callback && action == "back" { return .show(.value(scope, field)) }
            guard !callback else { throw expired }
            return .edit(command(scope: scope, field: field, value: action))
        }
    }

    private func fieldButtons(_ fields: [Field]) -> [(String, String)] {
        fields.map { ($0.label, $0.rawValue) }
    }

    private func command(scope: String, field: Field, value: String) -> String {
        if field == .reminders { return "/setreminders \(value)" }
        return "/setrule \(scope) \(field.rawValue) \(value)"
    }
}
