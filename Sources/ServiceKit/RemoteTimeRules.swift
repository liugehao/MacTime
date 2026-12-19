import Foundation
import TimeCore

enum RemoteTimeRules {
    enum Template: String, CaseIterable {
        case weekday, weekend

        var title: String { self == .weekday ? "工作日" : "休息日" }
        func rule(in configuration: Configuration) -> DayRule {
            self == .weekday ? configuration.weekday : configuration.weekend
        }
    }

    static func settings(for scope: Scope, configuration: Configuration) -> String {
        var heading = "\(scope.title) · \(configuration.effectiveTimeZone.identifier)"
        if case .date(_, let key) = scope,
           let saved = configuration.dates.first(where: { $0.id == key }), !saved.title.isEmpty {
            heading += "\n日期备注：\(saved.title.prefix(80))"
        }
        return """
        \(heading)
        \(ruleDetails(scope.rule(in: configuration)))
        全局提前提醒：\(reminders(configuration.reminderMinutes))
        """
    }

    private static func ruleDetails(_ rule: DayRule) -> String {
        """
        每日额度：\(quota(rule))
        每轮使用：\(rule.workMinutes) 分钟
        连续休息：\(rule.restMinutes) 分钟
        允许使用时段：\(windows(rule.windows, empty: "全天按其他规则执行"))
        禁止使用时段：\(windows(rule.blockedWindows ?? [], empty: "未设置"))
        """
    }

    static func reminderSettings(_ configuration: Configuration) -> String {
        "当前全局提前提醒：\(reminders(configuration.reminderMinutes))"
    }

    static func edit(_ text: String, configuration: Configuration, now: Date) throws -> (configuration: Configuration, description: String) {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var updated = configuration
        let description: String
        if parts.first == "/setreminders" {
            let values = parts.dropFirst().joined(separator: " ").split(separator: ",", omittingEmptySubsequences: false)
            let minutes = values.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard !minutes.isEmpty, minutes.count == values.count, Set(minutes).count == minutes.count,
                  minutes.allSatisfy({ (1...1440).contains($0) }) else {
                throw CoreError.invalid("请填写不重复的提前分钟数（1–1440），例如 /setreminders 5,3,1")
            }
            updated.reminderMinutes = minutes.sorted(by: >)
            description = "全局提前提醒：\(reminders(configuration.reminderMinutes)) → \(reminders(updated.reminderMinutes))"
        } else {
            guard parts.count >= 4 else { throw CoreError.invalid("示例：/setrule weekday daily 120。发送 /rules 查看设置。") }
            let scope = try Scope(parts[1], configuration: configuration, now: now)
            var rule = scope.rule(in: configuration)
            let field = parts[2]
            let value = parts.dropFirst(3).joined(separator: " ")
            if field == "use" {
                guard case .date = scope, let template = Template(rawValue: value) else {
                    throw CoreError.invalid("请为今天、明天或指定日期选择工作日或休息日规则。")
                }
                let rule = template.rule(in: configuration)
                scope.save(rule, in: &updated, dateTitle: "已套用\(template.title)规则")
                try updated.validate()
                return (updated, """
                \(scope.title) · \(configuration.effectiveTimeZone.identifier)
                套用\(template.title)默认规则，替换该日期的整套时间规则。
                \(ruleDetails(rule))
                如果是今天，额度和时段立即更新，每轮使用和休息时长从下一轮生效。
                """)
            }
            let change: String
            switch field {
            case "daily":
                let old = quota(rule)
                rule.dailyMinutes = try value == "unlimited" ? nil : minutes(value, range: 0...1440)
                change = "每日额度：\(old) → \(quota(rule))"
            case "work":
                let old = rule.workMinutes
                rule.workMinutes = try minutes(value, range: 1...1440)
                change = "每轮使用：\(old) → \(rule.workMinutes) 分钟（下轮生效）"
            case "rest":
                let old = rule.restMinutes
                rule.restMinutes = try minutes(value, range: 1...1440)
                change = "连续休息：\(old) → \(rule.restMinutes) 分钟（下轮生效）"
            case "allow":
                let old = windows(rule.windows, empty: "全天按其他规则执行")
                rule.windows = try parseWindows(value)
                change = "允许使用时段：\(old) → \(windows(rule.windows, empty: "全天按其他规则执行"))"
            case "block":
                let old = windows(rule.blockedWindows ?? [], empty: "未设置")
                let parsed = try parseWindows(value)
                rule.blockedWindows = parsed.isEmpty ? nil : parsed
                change = "禁止使用时段：\(old) → \(windows(parsed, empty: "清空"))"
            default: throw CoreError.invalid("规则字段可填 daily、work、rest、allow、block 或 use。发送 /rules 打开菜单。")
            }
            scope.save(rule, in: &updated)
            description = "\(scope.title)\n\(change)"
        }
        try updated.validate()
        return (updated, description)
    }

    enum Scope {
        case weekday, weekend, weekly(Int, String), date(Date, String)

        init(_ key: String, configuration: Configuration, now: Date) throws {
            switch key {
            case "weekday": self = .weekday
            case "weekend": self = .weekend
            case "today": self = .date(now, configuration.dayKey(now))
            case "tomorrow":
                guard let date = configuration.calendar.date(byAdding: .day, value: 1, to: now) else {
                    throw CoreError.invalid("无法计算明天的日期")
                }
                self = .date(date, configuration.dayKey(date))
            default:
                let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
                let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
                if let index = weekdays.firstIndex(of: key) {
                    self = .weekly(index + 1, names[index])
                } else {
                    let formatter = DateFormatter()
                    formatter.calendar = configuration.calendar
                    formatter.timeZone = configuration.effectiveTimeZone
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "yyyy-MM-dd"
                    formatter.isLenient = false
                    guard let date = formatter.date(from: key), configuration.dayKey(date) == key else {
                        throw CoreError.invalid("请选择 weekday、weekend、today、tomorrow、mon 至 sun 或有效日期 YYYY-MM-DD")
                    }
                    self = .date(date, key)
                }
            }
        }

        var title: String {
            switch self {
            case .weekday: return "工作日默认规则"
            case .weekend: return "休息日默认规则"
            case .weekly(_, let name): return "\(name)规则"
            case .date(_, let key): return "\(key) 日期规则"
            }
        }

        func rule(in configuration: Configuration) -> DayRule {
            switch self {
            case .weekday: return configuration.weekday
            case .weekend: return configuration.weekend
            case .weekly(let day, _):
                return configuration.weekly[String(day)] ?? ([1, 7].contains(day) ? configuration.weekend : configuration.weekday)
            case .date(let date, _): return configuration.rule(at: date)
            }
        }

        func save(_ rule: DayRule, in configuration: inout Configuration, dateTitle: String? = nil) {
            switch self {
            case .weekday: configuration.weekday = rule
            case .weekend: configuration.weekend = rule
            case .weekly(let day, _): configuration.weekly[String(day)] = rule
            case .date(_, let key):
                if let index = configuration.dates.firstIndex(where: { $0.id == key }) {
                    configuration.dates[index].rule = rule
                    if let dateTitle { configuration.dates[index].title = dateTitle }
                } else {
                    configuration.dates.append(DateRule(id: key, title: dateTitle ?? "指定日期", rule: rule))
                }
            }
        }
    }

    private static func quota(_ rule: DayRule) -> String {
        rule.dailyMinutes.map { "\($0) 分钟" } ?? "不限"
    }

    private static func reminders(_ minutes: [Int]) -> String {
        let preview = minutes.sorted(by: >).prefix(20).map(String.init).joined(separator: "、")
        return minutes.count > 20 ? preview + " 等 \(minutes.count) 个提醒" : preview + " 分钟"
    }

    static func windows(_ rules: [WindowRule], empty: String) -> String {
        guard !rules.isEmpty else { return empty }
        let preview = rules.prefix(12).map(\.timeRange).joined(separator: "，")
        return rules.count > 12 ? preview + " 等 \(rules.count) 段" : preview
    }

    private static func minutes(_ value: String, range: ClosedRange<Int>) throws -> Int {
        guard let number = Int(value), range.contains(number) else {
            throw CoreError.invalid("分钟数必须是 \(range.lowerBound)–\(range.upperBound) 之间的整数")
        }
        return number
    }

    private static func parseWindows(_ value: String) throws -> [WindowRule] {
        if value == "clear" { return [] }
        let error = CoreError.invalid("时段请填写 HH:MM-HH:MM，多段用逗号分隔。跨午夜拆成两段，24:00 仅作为结束时间。")
        func minute(_ time: Substring) -> Int? {
            let parts = time.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ $0.utf8.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let hour = Int(parts[0]), let minute = Int(parts[1]), hour <= 24, minute < 60 else { return nil }
            return hour * 60 + minute
        }
        return try value.split(separator: ",", omittingEmptySubsequences: false).map { entry in
            let bounds = entry.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
            guard bounds.count == 2, let start = minute(bounds[0]), let end = minute(bounds[1]),
                  start < end, end <= 1440 else { throw error }
            return WindowRule(start: start, end: end)
        }
    }
}
