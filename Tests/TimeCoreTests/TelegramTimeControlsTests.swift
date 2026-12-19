import XCTest
@testable import ServiceKit
import TimeCore

final class TelegramTimeControlsTests: XCTestCase {
    private func withBot(_ body: (StateStore, (Int64, String, Bool, Bool) -> [[(String, String)]], () -> String) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try StateStore(directory: directory, requireRoot: false)
        let admin = TelegramUser(id: 7, first_name: "Admin", username: nil)
        let outsider = TelegramUser(id: 8, first_name: "Other", username: nil)
        let chat = TelegramChat(id: 7, type: "private")
        var initial = Snapshot()
        initial.remoteAdmin = RemoteAdmin(userID: admin.id, chatID: chat.id, name: admin.first_name)
        initial.configuration.enabled = true
        try store.save(initial)
        let host = try ServiceHost(preview: true, directory: directory)
        var lastReply = ""

        func deliver(_ id: Int64, _ text: String, callback: Bool, authorized: Bool) -> [[(String, String)]] {
            let user = authorized ? admin : outsider
            let message = TelegramMessage(message_id: id, from: user, chat: chat, date: Date().timeIntervalSince1970,
                                          text: text, forward_origin: nil)
            let query = callback ? TelegramCallback(id: String(id), from: user, message: message, data: text) : nil
            let update = TelegramUpdate(update_id: id, message: callback ? nil : message, callback_query: query)
            var buttons: [[(String, String)]] = []
            lastReply = ""
            XCTAssertTrue(host.queue.sync {
                host.receive(update) { _, text, rows in
                    lastReply = text
                    buttons = rows
                }
            })
            return buttons
        }
        try body(store, deliver, { lastReply })
    }

    func testBoundAdminCanConfirmEditsAndDeductExactlyOnce() throws {
        try withBot { store, deliver, _ in
            XCTAssertTrue(deliver(1, "/setrule weekday rest 10", false, false).isEmpty)
            let edit = try XCTUnwrap(deliver(2, "/setrule weekday rest 10", false, true).first?.first?.1)
            XCTAssertEqual(try store.load().configuration.weekday.restMinutes, 15)
            _ = deliver(3, edit, true, true)
            XCTAssertEqual(try store.load().configuration.weekday.restMinutes, 10)

            let presets = deliver(4, "/reducetime", false, true)
            let preset = try XCTUnwrap(presets.first?.last?.1)
            let deduction = try XCTUnwrap(deliver(5, preset, true, true).first?.first?.1)
            XCTAssertTrue(try store.load().state.days.isEmpty)
            _ = deliver(6, deduction, true, false)
            XCTAssertTrue(try store.load().state.days.isEmpty)
            _ = deliver(7, deduction, true, true)
            _ = deliver(7, deduction, true, true)
            _ = deliver(8, deduction, true, true)
            let stored = try store.load()
            let day = stored.configuration.dayKey(stored.savedAt)
            XCTAssertEqual(stored.state.days[day]?.extra, -1800)
            XCTAssertEqual(stored.state.days[day]?.used, 0)
            XCTAssertEqual(stored.state.events.filter { $0.text.contains("额度扣减") }.count, 1)
            XCTAssertEqual(stored.lastUpdateID, 8)
        }
    }

    func testRuleMenuSupportsPresetsCustomInputBackAndCancel() throws {
        try withBot { store, deliver, _ in
            var id: Int64 = 0
            func send(_ text: String, callback: Bool = false) -> [(String, String)] {
                id += 1
                return Array(deliver(id, text, callback, true).joined())
            }
            func tap(_ label: String, in buttons: [(String, String)]) throws -> [(String, String)] {
                let data = try XCTUnwrap(buttons.first { $0.0 == label }?.1)
                XCTAssertLessThanOrEqual(data.utf8.count, 64)
                return send(data, callback: true)
            }

            let status = send("/status")
            let scopes = try tap("时间规则", in: status)
            let weekday = try tap("工作日", in: scopes)
            XCTAssertTrue(try tap("休息日", in: scopes).isEmpty)
            let rest = try tap("连续休息", in: weekday)
            let choices = try tap("返回", in: rest)
            let block = try tap("禁止时段", in: choices)
            let preset = try tap("22:00–次日 07:00", in: block)
            XCTAssertNil(try store.load().configuration.weekday.blockedWindows)
            let saved = try tap("确认执行", in: preset)
            XCTAssertEqual(try store.load().configuration.weekday.blockedWindows?.map(\.start), [0, 1320])

            let reopened = try tap("继续修改时间规则", in: saved)
            let date = try tap("指定日期…", in: reopened)
            XCTAssertTrue(send("2031-02-30").isEmpty)
            let fields = send("2031-02-28")
            let daily = try tap("每日额度", in: fields)
            _ = try tap("自定义…", in: daily)
            XCTAssertTrue(send("-1").isEmpty)
            let preview = send("75")
            XCTAssertTrue(try store.load().configuration.dates.isEmpty)
            _ = try tap("确认执行", in: preview)
            XCTAssertEqual(try store.load().configuration.dates.first?.rule.dailyMinutes, 75)
            XCTAssertTrue(try tap("返回", in: date).isEmpty)

            let newScopes = send("/rules")
            let reminders = try tap("全局提醒", in: newScopes)
            let changes = try tap("提前 10、5、1 分钟", in: reminders)
            _ = try tap("取消", in: changes)
            XCTAssertTrue(try tap("确认执行", in: changes).isEmpty)
            XCTAssertEqual(try store.load().configuration.reminderMinutes, [5, 3, 1])
            XCTAssertNil(try store.load().telegramNotes)
        }
    }

    func testSavedTodayWindowsAreShownInConfirmationAndStatus() throws {
        try withBot { store, deliver, reply in
            let pending = deliver(1, "/setrule today allow 00:00-24:00", false, true)
            let confirm = try XCTUnwrap(pending.first?.first?.1)
            _ = deliver(2, confirm, true, true)
            XCTAssertTrue(reply().contains("时间规则已保存"))
            XCTAssertEqual(try store.load().configuration.dates.first?.rule.windows.first?.end, 1440)
            for (id, command) in [(Int64(3), "/status"), (4, "/rules"), (5, "/rules today")] {
                _ = deliver(id, command, false, true)
                XCTAssertTrue(reply().contains("00:00–24:00"), command)
                XCTAssertTrue(reply().contains("当前时段允许使用"), command)
            }
        }
    }

    func testDateMenuCanApplyAWholeTemplateWithConfirmation() throws {
        try withBot { store, deliver, reply in
            func button(_ label: String, in rows: [[(String, String)]]) throws -> String {
                try XCTUnwrap(rows.joined().first { $0.0 == label }?.1)
            }

            let root = deliver(1, "/rules", false, true)
            let tomorrow = try button("明天", in: root)
            let dateMenu = deliver(2, tomorrow, true, true)
            let useWeekend = try button("设为休息日", in: dateMenu)
            let confirmation = deliver(3, useWeekend, true, true)
            XCTAssertTrue(reply().contains("套用休息日默认规则"))
            XCTAssertTrue(try store.load().configuration.dates.isEmpty)
            _ = deliver(4, try button("确认执行", in: confirmation), true, true)
            let saved = try store.load()
            let nextDay = try XCTUnwrap(saved.configuration.calendar.date(byAdding: .day, value: 1, to: saved.savedAt))
            let override = try XCTUnwrap(saved.configuration.dates.first)
            XCTAssertEqual(override.id, saved.configuration.dayKey(nextDay))
            XCTAssertEqual(override.rule, saved.configuration.weekend)
            XCTAssertTrue(reply().contains("时间规则已保存"))

            let namedDate = deliver(5, "/rules 2031-02-28", false, true)
            let useWeekday = try button("设为工作日", in: namedDate)
            let otherConfirmation = deliver(6, useWeekday, true, true)
            _ = deliver(7, try button("确认执行", in: otherConfirmation), true, true)
            let updated = try store.load().configuration
            XCTAssertEqual(updated.dates.first(where: { $0.id == "2031-02-28" })?.rule, updated.weekday)
            XCTAssertEqual(updated.dates.first(where: { $0.id == override.id })?.rule, updated.weekend)
        }
    }

    func testTelegramNotesAreSavedOnceAndCannotRunCommands() throws {
        try withBot { store, deliver, reply in
            _ = deliver(1, "陌生人发来的消息", false, false)
            XCTAssertNil(try store.load().telegramNotes)

            _ = deliver(2, "/message /lock 30m", false, true)
            XCTAssertTrue(reply().contains("消息已存到 Mac"))
            _ = deliver(2, "/message /lock 30m", false, true)
            _ = deliver(3, "吃饭了\n请保存文件", false, true)
            _ = deliver(4, "/message \(String(repeating: "字", count: 1001))", false, true)
            XCTAssertTrue(reply().contains("1000 字"))
            let stored = try store.load()
            XCTAssertEqual(stored.telegramNotes?.map(\.text), ["/lock 30m", "吃饭了\n请保存文件"])
            XCTAssertFalse(stored.state.remoteLocked)
        }
    }
}
