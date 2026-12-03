import XCTest
@testable import Renamer

final class AppVersionTests: XCTestCase {
    func testMatchesVersionFile() throws {
        let versionFile = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VERSION")
        let fileVersion = try String(contentsOf: versionFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(AppVersion.current, fileVersion, "Update AppVersion.current when VERSION changes")
    }
}
