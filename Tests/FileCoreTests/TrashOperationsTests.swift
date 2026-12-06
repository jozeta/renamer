import XCTest
@testable import FileCore

/// Trash, restore and permanent delete. Uses the real Trash for generated files only, and removes
/// whatever a test put there.
final class TrashOperationsTests: XCTestCase {
    private var temp: TempDir!
    private var operations: FileOperations!
    private var trashed: [URL] = []

    override func setUp() {
        temp = TempDir()
        operations = FileOperations(protected: ProtectedPaths(rules: []))
        trashed = []
    }

    override func tearDown() {
        for url in trashed { try? FileManager.default.removeItem(at: url) }
        temp.remove()
    }

    private func failure<T>(_ result: Result<T, FileOperationError>) -> FileOperationError? {
        if case let .failure(error) = result { return error }
        return nil
    }

    private func trash(_ url: URL) async throws -> URL {
        let location = try await operations.trash(url).get()
        trashed.append(location)
        return location
    }

    func testTrashMovesTheFileToTheTrash() async throws {
        let file = temp.file("a.txt", bytes: 7)
        let location = try await trash(file)
        XCTAssertEqual(temp.names(), [])
        XCTAssertEqual(FileManager.default.contents(atPath: location.path)?.count, 7)
    }

    func testRestorePutsTheFileBack() async throws {
        let file = temp.file("a.txt", bytes: 7)
        let location = try await trash(file)
        try await operations.restore(location, to: file).get()
        XCTAssertEqual(temp.names(), ["a.txt"])
        XCTAssertEqual(FileManager.default.contents(atPath: file.path)?.count, 7)
        XCTAssertFalse(FileManager.default.fileExists(atPath: location.path))
    }

    func testRestoreNeverOverwrites() async throws {
        let file = temp.file("a.txt", bytes: 7)
        let location = try await trash(file)
        _ = temp.file("a.txt", bytes: 2) // the name has been taken since
        let result = await operations.restore(location, to: file)
        XCTAssertEqual(failure(result), .targetExists(file.standardizedFileURL))
        XCTAssertEqual(FileManager.default.contents(atPath: file.path)?.count, 2)
        XCTAssertEqual(FileManager.default.contents(atPath: location.path)?.count, 7)
    }

    func testRestoreOfAnItemNoLongerInTheTrash() async throws {
        let file = temp.file("a.txt")
        let location = try await trash(file)
        try FileManager.default.removeItem(at: location)
        let result = await operations.restore(location, to: file)
        XCTAssertEqual(failure(result), .sourceMissing(location.standardizedFileURL))
    }

    func testProtectedPathsAreRefused() async throws {
        let file = temp.file("a.txt")
        let rule = PathRule(path: temp.url.path, kind: .deny)
        let guarded = FileOperations(protected: ProtectedPaths(rules: [rule]))
        let trashResult = await guarded.trash(file)
        XCTAssertEqual(failure(trashResult), .protected(rule))
        let deleteResult = await guarded.deletePermanently(file)
        XCTAssertEqual(failure(deleteResult), .protected(rule))
        XCTAssertEqual(temp.names(), ["a.txt"])

        // Restoring into a protected folder is refused too.
        let location = try await trash(file)
        let restoreResult = await guarded.restore(location, to: file)
        XCTAssertEqual(failure(restoreResult), .protected(rule))
    }

    func testTrashOfAMissingFile() async {
        let missing = temp.url.appendingPathComponent("gone.txt")
        let result = await operations.trash(missing)
        XCTAssertEqual(failure(result), .sourceMissing(missing.standardizedFileURL))
    }

    func testDeletePermanentlyRemovesTheFile() async throws {
        let file = temp.file("a.txt")
        try await operations.deletePermanently(file).get()
        XCTAssertEqual(temp.names(), [])
    }

    // MARK: Drives without a Trash

    func testTheStartupDiskHasATrash() {
        XCTAssertTrue(FileOperations.hasTrash(for: temp.file("a.txt")))
    }

    func testEachVolumeIsCheckedOnce() {
        let urls = [temp.file("a.txt"), temp.file("b.txt"), temp.file("sub/c.txt")]
        var checks = 0
        let without = FileOperations.withoutTrash(urls) { _ in
            checks += 1
            return false
        }
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(without, Set(urls))
        XCTAssertTrue(FileOperations.withoutTrash(urls) { _ in true }.isEmpty)
    }
}
