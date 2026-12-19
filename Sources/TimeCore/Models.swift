import Foundation

public enum Identity {
    public static let app = "com.leo.mactime"
    public static let daemon = "com.leo.mactime.daemon"
    public static let daemonPlist = daemon + ".plist"
    public static let agentPlist = "com.leo.mactime.agent.plist"
}

public struct HotKey: Codable, Equatable, Sendable {
    public var keyCode: UInt32 = 17 // ANSI T
    public var modifiers: UInt32 = 0x0100 | 0x0800 | 0x1000 // command, option, control
    public var label: String = "⌃⌥⌘T"
    public init() {}
}

public struct WindowRule: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Int = 18 * 60
    public var end: Int = 21 * 60
    public init(start: Int = 1080, end: Int = 1260) { self.start = start; self.end = end }
    public func contains(_ minute: Int) -> Bool { start <= minute && minute < end }
    public var timeRange: String {
        String(format: "%02d:%02d–%02d:%02d", start / 60, start % 60, end / 60, end % 60)
    }
}

public struct DayRule: Codable, Equatable, Sendable {
    /// nil = unlimited; zero = prohibited.
    public var dailyMinutes: Int? = 120
    public var workMinutes: Int = 45
    public var restMinutes: Int = 15
    public var windows: [WindowRule] = []
    public var blockedWindows: [WindowRule]? = nil
    public init(dailyMinutes: Int? = 120, workMinutes: Int = 45, restMinutes: Int = 15) {
        self.dailyMinutes = dailyMinutes; self.workMinutes = workMinutes; self.restMinutes = restMinutes
    }
}

public struct DateRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String // yyyy-MM-dd
    public var title: String
    public var rule: DayRule
    public init(id: String, title: String, rule: DayRule) { self.id = id; self.title = title; self.rule = rule }
}

public struct AppRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String // bundle identifier
    public var name: String
    public var minutes: Int?
    public var groupID: String?
    public init(id: String, name: String, minutes: Int? = 30, groupID: String? = nil) {
        self.id = id; self.name = name; self.minutes = minutes; self.groupID = groupID
    }
}

public struct GroupRule: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name: String = "游戏"
    public var minutes: Int = 60
    public init(name: String = "游戏", minutes: Int = 60) { self.name = name; self.minutes = minutes }
}

public struct ProxySettings: Codable, Equatable, Sendable {
    public var mode: String = "system"
    public var host: String = "127.0.0.1"
    public var port: Int = 7890
    public init() {}
}

public struct Configuration: Codable, Equatable, Sendable {
    public var enabled = false
    public var targetUID: UInt32 = 501
    public var deviceName = "我的 Mac"
    public var timeZoneID = TimeZone.current.identifier
    public var followsSystemTimeZone: Bool? = nil
    public var effectiveTimeZone: TimeZone { followsSystemTimeZone == false ? (TimeZone(identifier: timeZoneID) ?? .autoupdatingCurrent) : .autoupdatingCurrent }
    public var weekday = DayRule()
    public var weekend = DayRule(dailyMinutes: 240)
    public var weekly: [String: DayRule] = [:] // Calendar weekday: Sunday = 1
    public var dates: [DateRule] = []
    public var apps: [AppRule] = []
    public var groups: [GroupRule] = []
    public var reminderMinutes = [5, 3, 1]
    public var sound = true
    public var idleMinutes = 5
    public var countWhileUnlocked = false
    public var hotKey = HotKey()
    public var proxy = ProxySettings()
    public init() {}
    public var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = effectiveTimeZone
        return c
    }
    public func dayKey(_ date: Date) -> String {
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }
    public func rule(at date: Date) -> DayRule {
        resolvedRule(at: date).rule
    }
    enum RuleSource {
        case date, weekly(Int), weekday, weekend
    }
    func resolvedRule(at date: Date) -> (rule: DayRule, source: RuleSource) {
        if let override = dates.first(where: { $0.id == dayKey(date) }) { return (override.rule, .date) }
        let weekdayNumber = calendar.component(.weekday, from: date)
        if let rule = weekly[String(weekdayNumber)] { return (rule, .weekly(weekdayNumber)) }
        return [1, 7].contains(weekdayNumber) ? (weekend, .weekend) : (weekday, .weekday)
    }
    public func validate() throws {
        guard targetUID >= 501, !deviceName.trimmingCharacters(in: .whitespaces).isEmpty,
              deviceName.count <= 80, TimeZone(identifier: timeZoneID) != nil,
              (1...120).contains(idleMinutes), !reminderMinutes.isEmpty,
              reminderMinutes.allSatisfy({ (1...1440).contains($0) }),
              Set(reminderMinutes).count == reminderMinutes.count else { throw CoreError.invalid("账户、时区或提醒配置无效") }
        for r in [weekday, weekend] + Array(weekly.values) + dates.map(\.rule) {
            guard r.dailyMinutes.map({ (0...1440).contains($0) }) ?? true,
                  (1...1440).contains(r.workMinutes), (1...1440).contains(r.restMinutes),
                  (r.windows + (r.blockedWindows ?? [])).allSatisfy({ $0.start >= 0 && $0.end <= 1440 && $0.start < $0.end }) else {
                throw CoreError.invalid("额度应为 0–1440 分钟，使用与休息应为 1–1440 分钟；时段需在当天内")
            }
        }
        guard Set(dates.map(\.id)).count == dates.count, Set(apps.map(\.id)).count == apps.count,
              Set(groups.map(\.id)).count == groups.count else { throw CoreError.invalid("日期、应用或分组重复") }
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"; formatter.isLenient = false
        for d in dates {
            guard let date = formatter.date(from: d.id), dayKey(date) == d.id else { throw CoreError.invalid("日期必须为 yyyy-MM-dd") }
        }
        for app in apps {
            guard !app.id.isEmpty, !Self.protectedApps.contains(app.id),
                  app.minutes.map({ (0...1440).contains($0) }) ?? true,
                  app.groupID.map({ g in groups.contains(where: { $0.id == g }) }) ?? true else {
                throw CoreError.invalid("应用额度或分组无效，系统必要进程不能受限")
            }
        }
        guard groups.allSatisfy({ (0...1440).contains($0.minutes) }),
              hotKey.modifiers & (0x0100 | 0x1000) != 0,
              ["system", "direct", "http"].contains(proxy.mode),
              proxy.mode != "http" || (!proxy.host.isEmpty && (1...65535).contains(proxy.port)) else {
            throw CoreError.invalid("快捷键或代理配置无效")
        }
    }
    public static let protectedApps: Set<String> = [Identity.app, "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"]
}

public enum CoreError: Error, LocalizedError, Sendable {
    case invalid(String)
    public var errorDescription: String? { if case let .invalid(s) = self { return s }; return nil }
}

public struct Observation: Codable, Sendable {
    public var resting: Bool
    public var idleSeconds: Double
    public var frontmostBundleID: String?
    public init(resting: Bool = false, idleSeconds: Double = 0, frontmostBundleID: String? = nil) {
        self.resting = resting; self.idleSeconds = idleSeconds; self.frontmostBundleID = frontmostBundleID
    }
}

public struct UsageDay: Codable, Equatable, Sendable {
    public var used: Double = 0
    /// Net adjustment to today's quota in seconds.
    public var extra: Double = 0
    public var apps: [String: Double] = [:]
    public var appExtra: [String: Double] = [:]
    public var groupExtra: [String: Double] = [:]
    public init() {}
    public func dailyLimit(for rule: DayRule) -> Double? {
        rule.dailyMinutes.map { max(0, Double($0 * 60) + extra) }
    }
    public func dailyRemaining(for rule: DayRule) -> Double? {
        dailyLimit(for: rule).map { max(0, $0 - used) }
    }
}

public struct Lease: Codable, Equatable, Sendable {
    public var until: Date
    public var apps: Bool
    public var remote: Bool
    var remindedMinutes: Set<Int>?
    public init(until: Date, apps: Bool = false, remote: Bool = false) { self.until = until; self.apps = apps; self.remote = remote }
}

public struct Restriction: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var message: String
    public var seconds: Double?
    public init(_ id: String, _ message: String, seconds: Double? = nil) { self.id = id; self.message = message; self.seconds = seconds }
}

public struct AuditEvent: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var date: Date
    public var text: String
    public init(_ text: String, at date: Date) { self.text = text; self.date = date }
}

public struct MachineState: Codable, Sendable {
    public var days: [String: UsageDay] = [:]
    public var cycleUsed: Double = 0
    public var restAccumulated: Double = 0
    public var cycleWork: Double = 2700
    public var cycleRest: Double = 900
    public var cycleStarted = false
    public var awaitingContinuation: Bool? = nil
    public var voluntaryRest: Bool? = nil
    public var remoteLocked = false
    public var remoteUntil: Date?
    public var scheduledLock: Date?
    public var allowance: Lease?
    public var pauseUntil: Date?
    public var disabled = false
    public var reminders: Set<String> = []
    public var reminderGeneration = UUID().uuidString
    public var events: [AuditEvent] = []
    public init() {}
    public mutating func log(_ text: String, at now: Date) {
        events.append(AuditEvent(text, at: now)); events = Array(events.suffix(300))
    }
}

public struct Evaluation: Codable, Sendable {
    public var reasons: [Restriction] = []
    public var blockedApps: [String] = []
    public var countdowns: [String: Double] = [:]
    public var notices: [String] = []
    public var blocked: Bool { !reasons.isEmpty }
    public init() {}
}

public enum Control: Codable, Sendable {
    case lock(seconds: Double?)
    case lockUntil(Date)
    case lockIn(Double)
    case cancelScheduled
    case unlock
    case addTime(Double)
    case reduceTime(Double)
    case addApp(String, Double, group: Bool)
    case allow(Double, apps: Bool, remote: Bool)
    case skipBreak
    case pause(Double)
    case disable
    case resume
}

public func readableDuration(_ seconds: Double) -> String {
    let s = max(0, Int(ceil(seconds)))
    if s >= 3600 { return "\(s / 3600) 小时 \((s % 3600) / 60) 分钟" }
    return s >= 60 ? "\(s / 60) 分 \(s % 60) 秒" : "\(s) 秒"
}
