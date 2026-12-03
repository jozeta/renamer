import XCTest
@testable import FileCore

/// Files the user picks in an open or save panel: presets and reports.
final class UserFilesTests: XCTestCase {
    private var temp: TempDir!

    override func setUp() { temp = TempDir() }
    override func tearDown() { temp.remove() }

    func testReadsAFileWithinTheLimit() throws {
        let url = temp.file("preset.json")
        try Data("{}".utf8).write(to: url)
        XCTAssertEqual(try UserFiles.read(url, maximumSize: 10), Data("{}".utf8))
    }

    func testRefusesALargerFileWithoutReadingIt() {
        let url = temp.file("huge.json", bytes: 11)
        XCTAssertThrowsError(try UserFiles.read(url, maximumSize: 10)) { error in
            XCTAssertEqual(error as? UserFileError, .tooLarge)
        }
    }

    func testWritesAtomicallyAndReplacesWhatTheSavePanelAllowed() throws {
        let url = temp.url.appendingPathComponent("report.csv")
        try UserFiles.write(Data("one".utf8), to: url, protected: ProtectedPaths(rules: []))
        try UserFiles.write(Data("two".utf8), to: url, protected: ProtectedPaths(rules: []))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "two")
    }

    func testRefusesToWriteIntoAProtectedFolder() {
        let url = temp.url.appendingPathComponent("report.csv")
        let rules = ProtectedPaths(rules: [PathRule(path: temp.url.path, kind: .deny)])
        XCTAssertThrowsError(try UserFiles.write(Data("x".utf8), to: url, protected: rules)) { error in
            guard case .protected = error as? UserFileError else { return XCTFail("\(error)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
