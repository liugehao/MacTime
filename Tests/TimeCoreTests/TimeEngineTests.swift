import XCTest
@testable import TimeCore
@testable import ServiceKit

final class TimeEngineTests: XCTestCase {
    func date(_ value: String = "2026-10-30T12:00:00Z") -> Date { ISO8601DateFormatter().date(from: value)! }
    func engine(daily: Int = 120, work: Int = 45, rest: Int = 15) -> TimeEngine {
        var c = Configuration(); c.enabled = true; c.timeZoneID = "UTC"; c.followsSystemTimeZone = false
        c.weekday = DayRule(dailyMinutes: daily, workMinutes: work, restMinutes: rest); c.weekend = c.weekday
        return TimeEngine(configuration: c)
    }
    @discardableResult func run(_ engine: inout TimeEngine, seconds: Int, from start: Date, sample: Observation = Observation(), fresh: Bool = true) -> Date {
        for second in 0..<seconds {
            _ = engine.advance(from: start.addingTimeInterval(Double(second)), to: start.addingTimeInterval(Double(second + 1)), elapsed: 1, observation: sample, fresh: fresh)
        }
        return start.addingTimeInterval(Double(seconds))
    }
    func testDisabledDoesNotCharge() {
        var e = engine(); e.configuration.enabled = false
        let end = run(&e, seconds: 60, from: date())
        XCTAssertEqual(e.usage(at: end).used, 0); XCTAssertFalse(e.evaluate(at: end).blocked)
    }
    func testDailyLimitAndContinuousLimitCoexist() {
        var e = engine(daily: 1, work: 1, rest: 1)
        let end = run(&e, seconds: 60, from: date())
        XCTAssertEqual(Set(e.evaluate(at: end).reasons.map(\.id)), ["daily", "cycle"])
    }
    func testPartialRestDoesNotResetCycle() {
        var e = engine(work: 1, rest: 1)
        var t = run(&e, seconds: 30, from: date())
        t = run(&e, seconds: 20, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.state.cycleUsed, 30)
        t = run(&e, seconds: 1, from: t)
        XCTAssertEqual(e.state.restAccumulated, 0); XCTAssertEqual(e.state.cycleUsed, 31)
        _ = run(&e, seconds: 40, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.state.cycleUsed, 31)
    }
    func testFullRestResetsOnlyCycle() {
        var e = engine(work: 1, rest: 1)
        var t = run(&e, seconds: 30, from: date())
        t = run(&e, seconds: 60, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.state.cycleUsed, 0); XCTAssertEqual(e.usage(at: t).used, 30)
    }
    func testIdleCountsButDoesNotEarnRest() {
        var e = engine(); e.state.cycleUsed = 200
        let end = run(&e, seconds: 90, from: date(), sample: Observation(idleSeconds: 600))
        XCTAssertEqual(e.state.cycleUsed, 290); XCTAssertEqual(e.state.restAccumulated, 0); XCTAssertEqual(e.usage(at: end).used, 90)
    }
    func testMissingAgentCannotEarnRestOrFreeTime() {
        var e = engine(work: 1, rest: 1)
        _ = run(&e, seconds: 60, from: date(), sample: Observation(resting: true), fresh: false)
        XCTAssertEqual(e.state.cycleUsed, 60); XCTAssertEqual(e.state.restAccumulated, 0)
    }
    func testCountWhileUnlockedIncludesIdleVideo() {
        var e = engine(); e.configuration.countWhileUnlocked = true
        let end = run(&e, seconds: 20, from: date(), sample: Observation(idleSeconds: 2000))
        XCTAssertEqual(e.usage(at: end).used, 20)
    }
    func testVerifiedLongSystemSleepCompletesRestWithoutChargingUsage() {
        var e = engine(work: 45, rest: 15)
        let t = run(&e, seconds: 30, from: date())
        e.creditVerifiedSystemSleep(8 * 3600, at: t.addingTimeInterval(8 * 3600))
        XCTAssertEqual(e.state.cycleUsed, 0); XCTAssertEqual(e.usage(at: t).used, 30)
        XCTAssertEqual(e.state.restAccumulated, 0) // Cannot bank rest for a later cycle.
    }
    func testMidnightSplitsUsageWithoutResettingCycle() {
        var e = engine(); let start = date("2026-10-30T23:59:58Z")
        _ = e.advance(from: start, to: start.addingTimeInterval(4), elapsed: 4, observation: Observation())
        XCTAssertEqual(e.state.days["2026-10-30"]?.used, 2); XCTAssertEqual(e.state.days["2026-10-31"]?.used, 2)
        XCTAssertEqual(e.state.cycleUsed, 4)
    }
    func testDateOverridesWeekRule() throws {
        var e = engine(); e.configuration.dates = [DateRule(id: "2026-10-30", title: "节假日", rule: DayRule(dailyMinutes: 500))]
        try e.configuration.validate(); XCTAssertEqual(e.configuration.rule(at: date()).dailyMinutes, 500)
    }
    func testTodayScheduleShowsSavedOverrideAndCurrentEvaluation() {
        var e = engine()
        let now = date()
        let window = WindowRule(start: 12 * 60, end: 13 * 60)
        var rule = DayRule()
        rule.windows = [window]
        rule.blockedWindows = [WindowRule(start: 12 * 60 + 10, end: 12 * 60 + 20)]
        e.configuration.weekly["6"] = DayRule(dailyMinutes: 30)
        e.configuration.dates = [DateRule(id: "2026-10-30", title: "指定日期", rule: rule)]
        func schedule(_ engine: TimeEngine, at time: Date) -> TodaySchedule {
            TodaySchedule(configuration: engine.configuration, state: engine.state, evaluation: engine.evaluate(at: time), now: time)
        }
        XCTAssertEqual(schedule(e, at: now).source, "指定日期规则")
        XCTAssertEqual(schedule(e, at: now).allowed.map(\.timeRange), ["12:00–13:00"])
        XCTAssertTrue(schedule(e, at: now).status.contains("当前时段允许"))
        XCTAssertTrue(schedule(e, at: now.addingTimeInterval(600)).status.contains("当前处于禁止时段"))
        XCTAssertTrue(schedule(e, at: now.addingTimeInterval(3600)).status.contains("当前不在允许时段"))

        e.configuration.enabled = false
        XCTAssertTrue(schedule(e, at: now).status.contains("未启用"))
        e.configuration.enabled = true
        e.state.disabled = true
        XCTAssertTrue(schedule(e, at: now).status.contains("持续停用"))
        e.state.disabled = false
        e.state.pauseUntil = now.addingTimeInterval(60)
        XCTAssertTrue(schedule(e, at: now).status.contains("暂停中"))
        e.state.pauseUntil = nil
        e.state.allowance = Lease(until: now.addingTimeInterval(60))
        XCTAssertTrue(schedule(e, at: now).status.contains("临时放行"))
        XCTAssertEqual(schedule(e, at: now).allowed, [window])
    }
    func testAppGroupSharesTimeAndDoesNotAddToMachineUsage() {
        var e = engine(); let group = GroupRule(minutes: 1)
        e.configuration.groups = [group]
        e.configuration.apps = [AppRule(id: "test.game.a", name: "A", minutes: nil, groupID: group.id), AppRule(id: "test.game.b", name: "B", minutes: nil, groupID: group.id)]
        let t = run(&e, seconds: 20, from: date(), sample: Observation(frontmostBundleID: "test.game.a"))
        let end = run(&e, seconds: 40, from: t, sample: Observation(frontmostBundleID: "test.game.b"))
        XCTAssertEqual(Set(e.evaluate(at: end).blockedApps), ["test.game.a", "test.game.b"])
        XCTAssertEqual(e.usage(at: end).used, 60)
    }
    func testAddTimeDoesNotRemoveRemoteLock() throws {
        var e = engine(daily: 1); let t = run(&e, seconds: 60, from: date())
        try e.apply(.lock(seconds: nil), at: t); try e.apply(.addTime(60), at: t)
        XCTAssertEqual(e.evaluate(at: t).reasons.map(\.id), ["remote"])
    }
    func testAddingAllowanceUsesActualOverage() throws {
        var e = engine(daily: 1); let t = run(&e, seconds: 90, from: date())
        try e.apply(.addTime(60), at: t)
        XCTAssertEqual(e.evaluate(at: t).countdowns["daily"], 30)
    }
    func testDeductionPreservesUsageAndExpiresAtLocalMidnight() throws {
        var e = engine(daily: 120)
        e.configuration.timeZoneID = "Asia/Tokyo"
        let now = date("2026-10-30T14:59:59Z")
        let nextDay = now.addingTimeInterval(1)
        let key = e.configuration.dayKey(now)
        e.state.days[key] = UsageDay()
        e.state.days[key]?.used = 90 * 60
        try e.apply(.addTime(10 * 60), at: now)
        try e.apply(.reduceTime(40 * 60), at: now)
        XCTAssertEqual(e.usage(at: now).used, 90 * 60)
        XCTAssertEqual(e.usage(at: now).extra, -30 * 60)
        XCTAssertTrue(e.evaluate(at: now).reasons.contains { $0.id == "daily" })
        let restored = try JSONDecoder().decode(MachineState.self, from: JSONEncoder().encode(e.state))
        e.state = restored
        XCTAssertEqual(e.evaluate(at: now).countdowns["daily"], 0)
        XCTAssertEqual(e.evaluate(at: nextDay).countdowns["daily"], 120 * 60)
    }
    func testDeductionStopsAtZeroAndRejectsUnlimited() throws {
        var e = engine(daily: 10)
        let now = date()
        try e.apply(.reduceTime(30 * 60), at: now)
        XCTAssertEqual(e.usage(at: now).extra, -600)
        XCTAssertThrowsError(try e.apply(.reduceTime(60), at: now))
        try e.apply(.addTime(60), at: now)
        XCTAssertEqual(e.evaluate(at: now).countdowns["daily"], 60)
        e.configuration.weekday.dailyMinutes = nil
        XCTAssertThrowsError(try e.apply(.reduceTime(60), at: now))
        XCTAssertNil(e.evaluate(at: now).countdowns["daily"])
    }
    func testTimedAllowExpiresAndContinuesAccounting() throws {
        var e = engine(daily: 1, work: 1, rest: 1)
        var t = run(&e, seconds: 60, from: date()); try e.apply(.allow(30, apps: false, remote: false), at: t)
        XCTAssertFalse(e.evaluate(at: t).blocked)
        t = run(&e, seconds: 30, from: t)
        XCTAssertTrue(e.evaluate(at: t).blocked); XCTAssertEqual(e.usage(at: t).used, 90); XCTAssertEqual(e.state.cycleUsed, 90)
    }
    func testTimedAllowRemindsBeforeAndAtExpiry() throws {
        var e = engine(daily: 0)
        e.configuration.reminderMinutes = [1]
        let start = date()
        try e.apply(.allow(90, apps: false, remote: false), at: start)
        let reminder = e.advance(from: start.addingTimeInterval(29), to: start.addingTimeInterval(30),
                                 elapsed: 1, observation: Observation())
        XCTAssertFalse(reminder.blocked)
        XCTAssertTrue(reminder.notices.contains { $0.contains("临时放行还剩") })
        let following = e.advance(from: start.addingTimeInterval(30), to: start.addingTimeInterval(31),
                                  elapsed: 1, observation: Observation())
        XCTAssertTrue(following.notices.isEmpty)
        let expired = e.advance(from: start.addingTimeInterval(89), to: start.addingTimeInterval(90),
                                elapsed: 1, observation: Observation())
        XCTAssertEqual(expired.notices, ["临时放行已结束。"])
        XCTAssertTrue(expired.reasons.contains { $0.id == "daily" })
        XCTAssertNil(e.state.allowance)
        XCTAssertTrue(e.advance(from: start.addingTimeInterval(90), to: start.addingTimeInterval(91),
                                elapsed: 1, observation: Observation()).notices.isEmpty)
    }
    func testTimedAllowExpiryDuringSleepIsReportedOnWake() throws {
        var e = engine()
        let start = date()
        try e.apply(.allow(30, apps: false, remote: false), at: start)
        let awake = e.advance(from: start.addingTimeInterval(39), to: start.addingTimeInterval(40),
                              elapsed: 1, observation: Observation(), verifiedSleep: 15)
        XCTAssertEqual(awake.notices, ["临时放行已结束。"])
        XCTAssertFalse(awake.blocked)
        XCTAssertNil(e.state.allowance)
    }
    func testChangingReminderAtTwelveMinutesFortySecondsUpdatesCurrentAllowance() throws {
        for enabled in [true, false] {
            var e = engine()
            e.configuration.enabled = enabled
            let start = date()
            try e.apply(.allow(12 * 60 + 40, apps: false, remote: true), at: start)
            e.configuration.reminderMinutes = [12, 5, 3, 1]
            let boundary = start.addingTimeInterval(40)
            let before = e.advance(from: boundary.addingTimeInterval(-2), to: boundary.addingTimeInterval(-1),
                                   elapsed: 1, observation: Observation())
            XCTAssertTrue(before.notices.isEmpty)
            let reminder = e.advance(from: boundary.addingTimeInterval(-1), to: boundary,
                                     elapsed: 1, observation: Observation())
            XCTAssertEqual(reminder.notices, ["临时放行还剩 12 分 0 秒，请保存文件。"])
            e.state.reminders.removeAll()
            let after = e.advance(from: boundary, to: boundary.addingTimeInterval(1),
                                  elapsed: 1, observation: Observation())
            XCTAssertTrue(after.notices.isEmpty)
            let fiveMinuteBoundary = start.addingTimeInterval(460)
            let fiveMinuteReminder = e.advance(from: fiveMinuteBoundary.addingTimeInterval(-1), to: fiveMinuteBoundary,
                                               elapsed: 1, observation: Observation())
            XCTAssertEqual(fiveMinuteReminder.notices, ["临时放行还剩 5 分 0 秒，请保存文件。"])
        }
    }
    func testTimedAllowWarnsOnWakeAfterCrossingThreshold() throws {
        var e = engine()
        e.configuration.reminderMinutes = [5]
        let start = date()
        try e.apply(.allow(360, apps: false, remote: true), at: start)
        let wake = e.advance(from: start.addingTimeInterval(69), to: start.addingTimeInterval(70),
                             elapsed: 1, observation: Observation(), verifiedSleep: 30)
        XCTAssertEqual(wake.notices, ["临时放行还剩 4 分 50 秒，请保存文件。"])
        XCTAssertNotNil(e.state.allowance)
    }
    func testMachineAllowDoesNotRemoveApplicationLimit() throws {
        var e = engine(); e.configuration.apps = [AppRule(id: "test.game", name: "Game", minutes: 0)]
        try e.apply(.allow(60, apps: false, remote: false), at: date())
        XCTAssertEqual(e.evaluate(at: date()).blockedApps, ["test.game"])
    }
    func testNewRemoteLockRevokesDisablePauseAndAllow() throws {
        var e = engine(); try e.apply(.disable, at: date()); try e.apply(.pause(60), at: date()); try e.apply(.allow(60, apps: true, remote: true), at: date())
        try e.apply(.lock(seconds: 60), at: date())
        XCTAssertFalse(e.state.disabled); XCTAssertNil(e.state.pauseUntil); XCTAssertNil(e.state.allowance); XCTAssertTrue(e.evaluate(at: date()).blocked)
    }
    func testScheduledLockAndCancellation() throws {
        var e = engine(); try e.apply(.lockIn(10), at: date())
        e.expire(at: date().addingTimeInterval(9)); XCTAssertFalse(e.state.remoteLocked)
        e.expire(at: date().addingTimeInterval(10)); XCTAssertTrue(e.state.remoteLocked)
        try e.apply(.unlock, at: date()); XCTAssertFalse(e.state.remoteLocked)
        try e.apply(.lockIn(10), at: date()); try e.apply(.cancelScheduled, at: date()); e.expire(at: date().addingTimeInterval(20)); XCTAssertFalse(e.state.remoteLocked)
    }
    func testRestFinishingDoesNotClearRemoteLock() throws {
        var e = engine(work: 1, rest: 1); var t = run(&e, seconds: 60, from: date())
        try e.apply(.lock(seconds: nil), at: t)
        t = run(&e, seconds: 60, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.evaluate(at: t).reasons.map(\.id), ["remote", "continue"])
    }
    func testCurrentCycleKeepsItsSettingsUntilRestFinishes() {
        var e = engine(work: 1, rest: 1); var t = run(&e, seconds: 20, from: date())
        e.configuration.weekday.workMinutes = 10
        XCTAssertEqual(e.state.cycleWork, 60)
        t = run(&e, seconds: 60, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.state.cycleWork, 600)
    }
    func testReminderFiresOnceAndNotForIdleApps() {
        var e = engine(daily: 10, work: 10); e.configuration.reminderMinutes = [1]
        e.configuration.apps = [AppRule(id: "unused", name: "Unused", minutes: 1)]
        e.state.days["2026-10-30"] = UsageDay(); e.state.days["2026-10-30"]!.used = 539
        let a = e.advance(from: date(), to: date().addingTimeInterval(1), elapsed: 1, observation: Observation())
        XCTAssertEqual(a.notices.count, 1)
        let b = e.advance(from: date().addingTimeInterval(1), to: date().addingTimeInterval(2), elapsed: 1, observation: Observation())
        XCTAssertTrue(b.notices.isEmpty)
        XCTAssertFalse(a.notices.contains(where: { $0.contains("应用") }))
    }
    func testTimeWindowBoundary() {
        var e = engine(); e.configuration.weekday.windows = [WindowRule(start: 720, end: 721)]
        XCTAssertFalse(e.evaluate(at: date()).blocked)
        XCTAssertTrue(e.evaluate(at: date().addingTimeInterval(60)).reasons.contains(where: { $0.id == "window" }))
    }
    func testInvalidConfigurationsRejectProtectedAppsAndImpossibleDates() {
        var c = Configuration(); c.apps = [AppRule(id: "com.apple.finder", name: "Finder")]; XCTAssertThrowsError(try c.validate())
        c.apps = []; c.dates = [DateRule(id: "2026-02-30", title: "invalid", rule: DayRule())]; XCTAssertThrowsError(try c.validate())
    }
    func testInvalidControlDurationCannotMutateState() {
        var e = engine(); XCTAssertThrowsError(try e.apply(.addTime(.infinity), at: date())); XCTAssertEqual(e.usage(at: date()).extra, 0)
        XCTAssertThrowsError(try e.apply(.allow(-1, apps: true, remote: true), at: date())); XCTAssertNil(e.state.allowance)
    }
    func testSnapshotRoundTripKeepsRestrictionsAndUsage() throws {
        var e = engine(); let t = run(&e, seconds: 30, from: date()); try e.apply(.lock(seconds: nil), at: t)
        var value = Snapshot(); value.state = e.state; value.configuration = e.configuration
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try StateStore(directory: directory); try store.save(value)
        let copy = try store.load(); XCTAssertTrue(copy.state.remoteLocked); XCTAssertEqual(copy.state.cycleUsed, 30)
    }
    func testPasswordHashVerifiesUnicodeAndRejectsWrongPassword() throws {
        let record = try Secrets.password("一个安全的管理密码123")
        XCTAssertTrue(Secrets.verify("一个安全的管理密码123", record: record)); XCTAssertFalse(Secrets.verify("wrong-password", record: record))
        let second = try Secrets.password("一个安全的管理密码123"); XCTAssertNotEqual(record.derived, second.derived)
    }
    func testRemoteParserRejectsMissingUnitsAndPastDates() throws {
        XCTAssertThrowsError(try RemoteParser.seconds("30"))
        XCTAssertThrowsError(try RemoteParser.seconds("-1m"))
        XCTAssertThrowsError(try RemoteParser.parse("/lockuntil 2020-01-01 01:00", configuration: Configuration(), now: date()))
        XCTAssertEqual(try RemoteParser.seconds("2h"), 7200)
    }
}

extension TimeEngineTests {
    func testRestWaitsForExplicitContinuation() throws {
        var e = engine(work: 1, rest: 1)
        let start = date()
        let used = run(&e, seconds: 60, from: start)
        var resting = Observation(); resting.resting = true
        let rested = run(&e, seconds: 60, from: used, sample: resting)
        XCTAssertEqual(e.state.awaitingContinuation, true)
        let charged = e.usage(at: rested).used
        let later = run(&e, seconds: 120, from: rested)
        XCTAssertEqual(e.usage(at: later).used, charged)
        XCTAssertTrue(e.evaluate(at: later).blocked)
        try e.apply(.lock(seconds: nil), at: later)
        XCTAssertThrowsError(try e.continueUse(at: later))
        try e.apply(.unlock, at: later)
        try e.continueUse(at: later)
        XCTAssertFalse(e.evaluate(at: later).blocked)
        _ = run(&e, seconds: 10, from: later)
        XCTAssertEqual(e.state.cycleUsed, 10)
    }
}

extension TimeEngineTests {
    func testBlockedWindowsOverrideAllowedWindowsAndRespectBoundaries() throws {
        var e = engine()
        e.configuration.weekday.windows = [WindowRule(start: 0, end: 1440)]
        e.configuration.weekday.blockedWindows = [WindowRule(start: 12 * 60, end: 13 * 60)]
        e.configuration.weekend = e.configuration.weekday
        let start = date("2026-11-18T12:00:00Z")
        XCTAssertTrue(e.evaluate(at: start).reasons.contains { $0.id == "blockedWindow" })
        XCTAssertFalse(e.evaluate(at: start.addingTimeInterval(-1)).blocked)
        XCTAssertFalse(e.evaluate(at: start.addingTimeInterval(3600)).blocked)
        e.configuration.weekday.blockedWindows = [WindowRule(start: 1440, end: 1440)]
        XCTAssertThrowsError(try e.configuration.validate())
    }
}

extension TimeEngineTests {
    func testVoluntaryRestStopsChargingAndWaitsForContinue() throws {
        var e = engine(work: 10, rest: 1)
        var t = run(&e, seconds: 30, from: date())
        try e.beginRest(at: t)
        XCTAssertTrue(e.evaluate(at: t).blocked)
        XCTAssertThrowsError(try e.continueUse(at: t))
        t = run(&e, seconds: 60, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.usage(at: t).used, 30)
        XCTAssertEqual(e.state.awaitingContinuation, true)
        t = run(&e, seconds: 120, from: t)
        XCTAssertEqual(e.usage(at: t).used, 30)
        try e.continueUse(at: t)
        XCTAssertFalse(e.evaluate(at: t).blocked)
        t = run(&e, seconds: 10, from: t)
        XCTAssertEqual(e.usage(at: t).used, 40)
    }
}

extension TimeEngineTests {
    func testEarlyVoluntaryRestPreservesUsageAndOtherRestrictions() throws {
        var e = engine(work: 10, rest: 1)
        let t = run(&e, seconds: 30, from: date())
        try e.beginRest(at: t)
        e.endVoluntaryRest()
        XCTAssertEqual(e.state.cycleUsed, 30)
        XCTAssertEqual(e.usage(at: t).used, 30)
        XCTAssertFalse(e.evaluate(at: t).blocked)
        try e.beginRest(at: t)
        try e.apply(.unlock, at: t)
        XCTAssertFalse(e.evaluate(at: t).blocked)
        XCTAssertEqual(e.state.cycleUsed, 30)
        e.configuration.weekday.dailyMinutes = 0
        e.configuration.weekend.dailyMinutes = 0
        try e.beginRest(at: t)
        try e.apply(.unlock, at: t)
        XCTAssertTrue(e.evaluate(at: t).reasons.contains { $0.id == "daily" })
        e.state.cycleUsed = e.state.cycleWork
        e.endVoluntaryRest()
        XCTAssertTrue(e.evaluate(at: t).reasons.contains { $0.id == "cycle" })
    }
}

extension TimeEngineTests {
    func testApprovedAllowanceEndsVoluntaryRestAndCountsUntilExpiry() throws {
        var e = engine(daily: 0, work: 10, rest: 1)
        let t = date()
        try e.beginRest(at: t)
        XCTAssertTrue(e.evaluate(at: t).blocked)
        try e.apply(.allow(30, apps: false, remote: true), at: t)
        XCTAssertFalse(e.evaluate(at: t).blocked)
        XCTAssertNotEqual(e.state.voluntaryRest, true)
        let end = run(&e, seconds: 30, from: t)
        XCTAssertEqual(e.usage(at: end).used, 30)
        XCTAssertTrue(e.evaluate(at: end).reasons.contains { $0.id == "daily" })
        XCTAssertFalse(e.evaluate(at: end).reasons.contains { $0.id == "voluntaryRest" })
    }
    func testAllowanceReleasesCompletedRestWaitingScreen() throws {
        var e = engine(work: 10, rest: 1)
        let t = date()
        try e.beginRest(at: t)
        let end = run(&e, seconds: 60, from: t, sample: Observation(resting: true))
        XCTAssertEqual(e.state.awaitingContinuation, true)
        try e.apply(.allow(30, apps: false, remote: true), at: end)
        XCTAssertFalse(e.evaluate(at: end).blocked)
        _ = run(&e, seconds: 10, from: end)
        XCTAssertEqual(e.state.cycleUsed, 10)
    }
}
