import XCTest
@testable import FileCore

final class FileOperationsTests: XCTestCase {
    private var temp: TempDir!
    private var operations: FileOperations!

    override func setUp() {
        temp = TempDir()
        operations = FileOperations(protected: ProtectedPaths(rules: []))
    }

    override func tearDown() { temp.remove() }

    private func contents(_ url: URL) -> Data? { FileManager.default.contents(atPath: url.path) }

    func testRenamesAndKeepsContents() async throws {
        let source = temp.file("a.txt", bytes: 5)
        let result = await operations.rename(source, to: "b.txt")
        let renamed = try result.get()
        XCTAssertEqual(renamed.lastPathComponent, "b.txt")
        XCTAssertEqual(temp.names(), ["b.txt"])
        XCTAssertEqual(contents(renamed)?.count, 5)
    }

    func testRefusesToOverwrite() async {
        let source = temp.file("a.txt", bytes: 1)
        let existing = temp.file("c.txt", bytes: 2)
        let result = await operations.rename(source, to: "c.txt")
        XCTAssertEqual(result, .failure(.targetExists(existing.standardizedFileURL)))
        XCTAssertEqual(temp.names(), ["a.txt", "c.txt"])
        XCTAssertEqual(contents(existing)?.count, 2)
    }

    func testCaseOnlyRename() async throws {
        let source = temp.file("photo.jpg", bytes: 3)
        _ = try await operations.rename(source, to: "Photo.jpg").get()
        XCTAssertEqual(temp.names(), ["Photo.jpg"])
    }

    func testUnicodeNormalizationOnlyRename() async throws {
        let source = temp.file("Ma\u{0308}rta.txt") // decomposed
        _ = try await operations.rename(source, to: "M\u{00E4}rta.txt").get() // precomposed
        XCTAssertEqual(temp.names().map { Array($0.unicodeScalars) }, [Array("M\u{00E4}rta.txt".unicodeScalars)])
    }

    func testRejectsInvalidNames() async {
        let source = temp.file("a.txt")
        for bad in ["", "x/y", "nul\u{0}byte", String(repeating: "é", count: 128), ".", ".."] {
            let result = await operations.rename(source, to: bad)
            guard case .failure(.invalidName) = result else {
                return XCTFail("expected invalidName for \(bad.debugDescription), got \(result)")
            }
        }
        XCTAssertEqual(temp.names(), ["a.txt"])
    }

    func testAcceptsLongestValidName() async throws {
        let source = temp.file("a.txt")
        let name = String(repeating: "a", count: 251) + ".txt" // exactly 255 bytes
        _ = try await operations.rename(source, to: name).get()
        XCTAssertEqual(temp.names(), [name])
    }

    func testMissingSource() async {
        let missing = temp.url.appendingPathComponent("gone.txt")
        let result = await operations.rename(missing, to: "x.txt")
        XCTAssertEqual(result, .failure(.sourceMissing(missing.standardizedFileURL)))
    }

    func testProtectedSourceIsRefused() async {
        let source = temp.file("a.txt")
        let rule = PathRule(path: temp.url.path, kind: .deny)
        let guarded = FileOperations(protected: ProtectedPaths(rules: [rule]))
        let result = await guarded.rename(source, to: "b.txt")
        XCTAssertEqual(result, .failure(.protected(rule)))
        XCTAssertEqual(temp.names(), ["a.txt"])
    }

    func testDenyRuleOnTargetWinsOverAllowOnSource() async {
        let source = temp.file("tmp")
        let guarded = FileOperations(protected: ProtectedPaths(rules: [
            PathRule(path: temp.url.path, kind: .allow),
            PathRule(path: temp.url.appendingPathComponent("release").path, kind: .deny),
        ]))
        let result = await guarded.rename(source, to: "release")
        guard case .failure(.protected) = result else { return XCTFail("expected protected, got \(result)") }
        XCTAssertEqual(temp.names(), ["tmp"])
    }

    func testRefusesToRenameAFolderHoldingAProtectedFolder() async {
        temp.file("Finance/Taxes/2024.pdf")
        let guarded = FileOperations(protected: ProtectedPaths(rules: [
            PathRule(path: temp.url.appendingPathComponent("Finance/Taxes").path, kind: .deny),
        ]))
        let result = await guarded.rename(temp.url.appendingPathComponent("Finance"), to: "Finance-old")
        guard case .failure(.protected) = result else { return XCTFail("expected protected, got \(result)") }
        XCTAssertEqual(temp.names(), ["Finance"])
    }

    func testRenamingAFolderAboveALibraryIsAllowed() async {
        temp.file("Pictures/Photos Library.photoslibrary/database/x")
        let result = await operations.rename(temp.url.appendingPathComponent("Pictures"), to: "Old")
        // Renaming the folder above a library is fine: the library moves intact.
        XCTAssertNoThrow(try result.get())
    }

    func testUnchangedNameIsANoOp() async throws {
        let source = temp.file("same.txt")
        let result = try await operations.rename(source, to: "same.txt").get()
        XCTAssertEqual(result, source.standardizedFileURL)
    }

    func testErrorsHaveMessages() {
        XCTAssertFalse(FileOperationError.invalidName("x/y").message.isEmpty)
        XCTAssertTrue(FileOperationError.targetExists(URL(fileURLWithPath: "/a/b.txt")).message.contains("b.txt"))
    }
}
