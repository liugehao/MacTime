import XCTest
@testable import ServiceKit
import TimeCore

final class RemoteTimeRulesTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-10-30T15:00:00Z")!

    func testDateRulesUseDeviceTimeZoneAndInheritExistingRule() throws {
        var config = Configuration()
        config.followsSystemTimeZone = false
        config.timeZoneID = "Asia/Tokyo"
        config.weekly["7"] = DayRule(dailyMinutes: 25, workMinutes: 10)
        let result = try RemoteTimeRules.edit("/setrule today rest 8", configuration: config, now: now)
        XCTAssertEqual(result.configuration.dates.first?.id, "2026-10-31")
        XCTAssertEqual(result.configuration.rule(at: now), DayRule(dailyMinutes: 25, workMinutes: 10, restMinutes: 8))
        XCTAssertEqual(result.configuration.weekly, config.weekly)
        let revised = try RemoteTimeRules.edit("/setrule 2026-10-31 daily unlimited", configuration: result.configuration, now: now)
        XCTAssertEqual(revised.configuration.dates.count, 1)
        XCTAssertNil(revised.configuration.rule(at: now).dailyMinutes)
        let scope = try RemoteTimeRules.Scope("today", configuration: revised.configuration, now: now)
        XCTAssertTrue(RemoteTimeRules.settings(for: scope, configuration: revised.configuration).contains("2026-10-31"))
    }

    func testWindowAndReminderEditsPreserveOtherSettings() throws {
        var config = Configuration()
        config.weekday.windows = [WindowRule(start: 420, end: 1200)]
        let blocked = try RemoteTimeRules.edit("/setrule weekday block 00:00-07:00, 22:00-24:00", configuration: config, now: now).configuration
        XCTAssertEqual(blocked.weekday.blockedWindows?.map(\.start), [0, 1320])
        XCTAssertEqual(blocked.weekday.blockedWindows?.map(\.end), [420, 1440])
        XCTAssertEqual(blocked.weekday.windows, config.weekday.windows)
        let cleared = try RemoteTimeRules.edit("/setrule weekday allow clear", configuration: blocked, now: now).configuration
        XCTAssertTrue(cleared.weekday.windows.isEmpty)
        XCTAssertEqual(cleared.weekday.blockedWindows, blocked.weekday.blockedWindows)
        let reminders = try RemoteTimeRules.edit("/setreminders 1, 10, 3", configuration: cleared, now: now).configuration
        XCTAssertEqual(reminders.reminderMinutes, [10, 3, 1])
        XCTAssertEqual(reminders.weekday, cleared.weekday)
    }

    func testTemplateReplacesWholeDateRuleInDeviceTimeZone() throws {
        var config = Configuration()
        config.followsSystemTimeZone = false
        config.timeZoneID = "Asia/Tokyo"
        config.weekend = DayRule(dailyMinutes: 180, workMinutes: 40, restMinutes: 20)
        config.weekend.windows = [WindowRule(start: 540, end: 1200)]
        config.weekend.blockedWindows = [WindowRule(start: 720, end: 780)]
        config.dates = [DateRule(id: "2026-11-01", title: "旧规则", rule: DayRule(dailyMinutes: 30))]

        let result = try RemoteTimeRules.edit("/setrule tomorrow use weekend", configuration: config, now: now)
        XCTAssertEqual(result.configuration.dates.count, 1)
        XCTAssertEqual(result.configuration.dates.first?.id, "2026-11-01")
        XCTAssertEqual(result.configuration.dates.first?.rule, config.weekend)
        XCTAssertEqual(result.configuration.weekday, config.weekday)
        XCTAssertEqual(result.configuration.weekend, config.weekend)
        XCTAssertTrue(result.description.contains("09:00–20:00"))
        XCTAssertTrue(result.description.contains("12:00–13:00"))
        XCTAssertThrowsError(try RemoteTimeRules.edit("/setrule weekday use weekend", configuration: config, now: now))
    }

    func testInvalidInputIsRejectedAndDeductionRequiresConfirmation() throws {
        let config = Configuration()
        for command in ["/setrule today daily -1", "/setrule weekend work 0", "/setrule 2026-02-30 rest 10",
                        "/setrule today block 22:00-07:00", "/setrule today allow 12:60-24:00",
                        "/setreminders 5, 5", "/setreminders 5 3", "/setreminders 0"] {
            XCTAssertThrowsError(try RemoteTimeRules.edit(command, configuration: config, now: now), command)
        }
        let (control, confirm) = try RemoteParser.parse("/reducetime 30m", configuration: config, now: now)
        guard case .reduceTime(let seconds) = control else { return XCTFail("Expected a quota deduction") }
        XCTAssertEqual(seconds, 1800)
        XCTAssertTrue(confirm)
    }
}
