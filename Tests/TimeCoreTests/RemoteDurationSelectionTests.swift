import XCTest
@testable import ServiceKit
import TimeCore

final class RemoteDurationSelectionTests: XCTestCase {
    func testButtonsAndTypedDurationsUseExistingParser() throws {
        let now = Date()
        for command in RemoteDurationSelection.commands {
            let choice = RemoteDurationSelection(command: command, nonce: "abc", expires: now.addingTimeInterval(300), generation: "rules")
            let typed = try choice.resolve("30m", now: now, generation: "rules")
            XCTAssertEqual(typed, command + " 30m")
            XCTAssertEqual(try choice.resolve("duration:abc:30m", now: now, generation: "rules"), typed)
            XCTAssertNotNil(try RemoteParser.parse(typed, configuration: Configuration(), now: now).0)
            XCTAssertThrowsError(try choice.resolve("duration:old:30m", now: now, generation: "rules"))
            XCTAssertThrowsError(try choice.resolve("30m", now: now.addingTimeInterval(301), generation: "rules"))
            XCTAssertThrowsError(try choice.resolve("30m", now: now, generation: "changed"))
            XCTAssertThrowsError(try choice.resolve("invalid", now: now, generation: "rules"))
        }
    }
}
