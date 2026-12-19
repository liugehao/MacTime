import XCTest
import Darwin
@testable import ServiceKit

final class LocalTokenFileTests: XCTestCase {
    func testTokenSurvivesRecreationAndRejectsUnsafePermissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let vault = LocalTokenFile(directory: directory, owner: getuid())
        XCTAssertNil(try vault.read())
        try vault.write("test-only-token")
        XCTAssertEqual(try LocalTokenFile(directory: directory, owner: getuid()).read(), "test-only-token")
        let file = directory.appendingPathComponent("telegram-token.secret")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertThrowsError(try vault.read())
        try vault.write("replacement-token")
        XCTAssertEqual(try vault.read(), "replacement-token")
        try vault.delete()
        XCTAssertNil(try vault.read())
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: directory)
        XCTAssertThrowsError(try vault.read())
    }
}
