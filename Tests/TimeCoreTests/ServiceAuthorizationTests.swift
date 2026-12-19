import XCTest
import TimeCore
@testable import ServiceKit
import Darwin

final class ServiceAuthorizationTests: XCTestCase {
    func send(_ request: Request, to host: ServiceHost, peer: String = "test-peer") async throws -> Response {
        let data = try JSONEncoder().encode(request)
        let reply: Data = await withCheckedContinuation { c in host.request(data, peer: peer, uid: getuid(), reply: { c.resume(returning: $0) }) }
        return try JSONDecoder().decode(Response.self, from: reply)
    }
    func testMutationsRequirePasswordAndSessionIsBoundToConnection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        // No timer, keychain lookup, network, installation or desktop enforcement is started by this test.
        let host = try ServiceHost(preview: true, directory: directory)
        var setup = Request("setup"); setup.password = "test-password-123"; var config = Configuration(); config.targetUID = getuid(); setup.configuration = config
        let configured = try await send(setup, to: host); XCTAssertTrue(configured.ok); XCTAssertNotNil(configured.session)
        var control = Request("control"); control.control = .addTime(60)
        let denied = try await send(control, to: host); XCTAssertFalse(denied.ok)
        control.session = configured.session
        let wrongPeer = try await send(control, to: host, peer: "another-peer"); XCTAssertFalse(wrongPeer.ok)
        let accepted = try await send(control, to: host); XCTAssertTrue(accepted.ok)
        let key = accepted.status!.configuration.dayKey(accepted.status!.now)
        XCTAssertEqual(accepted.status?.state.days[key]?.extra, 60)
        var unbind = Request("unbind"); unbind.session = nil
        let unauthorizedUnbind = try await send(unbind, to: host); XCTAssertFalse(unauthorizedUnbind.ok)
    }

    func testStaleSettingsCannotOverwriteNewerRules() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try ServiceHost(preview: true, directory: directory)
        var config = Configuration()
        config.targetUID = getuid()
        config.followsSystemTimeZone = true
        var setup = Request("setup")
        setup.password = "test-password-123"
        setup.configuration = config
        let configured = try await send(setup, to: host)
        let original = try XCTUnwrap(configured.status?.configuration)
        var latest = original
        latest.weekday.restMinutes = 10
        var save = Request("configure", session: configured.session)
        save.expectedConfiguration = original
        save.configuration = latest
        let saved = try await send(save, to: host)
        XCTAssertTrue(saved.ok)

        var stale = original
        stale.reminderMinutes = [10]
        save.configuration = stale
        let rejected = try await send(save, to: host)
        XCTAssertFalse(rejected.ok)
        let status = try await send(Request("status", session: configured.session), to: host)
        XCTAssertEqual(status.status?.configuration, latest)
    }

    func testMacNotesRequireTelegramConnection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try ServiceHost(preview: true, directory: directory)
        var message = Request("sendTelegramMessage")
        message.messageText = "我马上休息"
        let response = try await send(message, to: host)
        XCTAssertFalse(response.ok)
        XCTAssertTrue(response.message.contains("Telegram 尚未绑定或连接"))
    }

    func testSavingReminderTimesImmediatelyPreservesActiveAllowance() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try ServiceHost(preview: true, directory: directory)
        var configuration = Configuration()
        configuration.targetUID = getuid()
        var setup = Request("setup")
        setup.configuration = configuration
        setup.password = "test-password-123"
        let configured = try await send(setup, to: host)
        var allow = Request("control", session: configured.session)
        allow.control = .allow(760, apps: false, remote: true)
        let allowed = try await send(allow, to: host)
        let previous = try XCTUnwrap(allowed.status)
        var reminders = Request("configureReminders", session: configured.session)
        reminders.reminderMinutes = [12, 5, 3, 1]
        reminders.expectedConfiguration = previous.configuration
        let saved = try await send(reminders, to: host)
        XCTAssertTrue(saved.ok)
        var expected = previous.configuration
        expected.reminderMinutes = [12, 5, 3, 1]
        XCTAssertEqual(saved.status?.configuration, expected)
        XCTAssertEqual(saved.status?.state.allowance, previous.state.allowance)
    }

    func testMacNoteIsSentToTheBoundChat() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var initial = Snapshot()
        initial.configuration.targetUID = getuid()
        initial.remoteAdmin = RemoteAdmin(userID: 123, chatID: 456, name: "管理员")
        try StateStore(directory: directory).save(initial)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TelegramSendStub.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = TelegramAPI(token: "123:offline-test", session: session)
        let host = try ServiceHost(preview: true, directory: directory, telegramAPI: api)
        var message = Request("sendTelegramMessage")
        message.messageText = "我马上休息"
        let response = try await send(message, to: host)
        XCTAssertTrue(response.ok)
        XCTAssertEqual(response.message, "消息已发送到 Telegram")
    }
}

private final class TelegramSendStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = requestBody().flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let fields = body as? [String: Any]
        let valid = request.url?.lastPathComponent == "sendMessage" && fields?["chat_id"] as? Int == 456
            && fields?["text"] as? String == "我的 Mac 发来的消息\n\n我马上休息"
        let result = valid ? #"{"ok":true,"result":{"message_id":1}}"# : #"{"ok":false,"error_code":400}"#
        client?.urlProtocol(self, didReceive: URLResponse(url: request.url!, mimeType: "application/json",
                                                          expectedContentLength: result.utf8.count, textEncodingName: "utf-8"),
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    private func requestBody() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { return data }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}
