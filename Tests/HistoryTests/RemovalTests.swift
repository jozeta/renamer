import XCTest
import FileCore
import RenameEngine
@testable import History

/// Moving duplicates to the Trash, deleting them permanently and restoring them, all journaled.
/// Uses the real Trash for generated files only, and empties out what each test put there.
final class RemovalTests: XCTestCase {
    private var root: URL!
    private var historyDir: URL!
    private var writer: JournalWriter!
    private var executor: RemovalExecutor!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-removal-\(UUID().uuidString)")
        root = base.appendingPathComponent("files")
        historyDir = base.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        writer = JournalWriter(directory: historyDir)
        executor = RemovalExecutor(writer: writer, operations: FileOperations(protected: ProtectedPaths(rules: [])))
    }

    override func tearDownWithError() throws {
        // Whatever is still in the Trash from this test goes for good.
        for journal in HistoryStore(directory: historyDir).all() {
            for entry in journal.removals ?? [] where !entry.restored {
                if let trashed = entry.trashed { try? FileManager.default.removeItem(atPath: trashed) }
            }
        }
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func make(_ names: [String]) throws -> [FileItem] {
        try names.map { name in
            let url = root.appendingPathComponent(name)
            try Data("contents of \(name)".utf8).write(to: url)
            return try FileItem.load(url)
        }
    }

    private func listing() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    private func names(_ failures: [JournalFailure]) -> [String] {
        failures.map { ($0.path as NSString).lastPathComponent }.sorted()
    }

    func testTrashingRecordsWhereEachFileWent() async throws {
        let items = try make(["a.txt", "b.txt", "c.txt"])
        let outcome = await executor.trash(items)
        XCTAssertEqual(outcome.done, 3)
        XCTAssertEqual(outcome.freed, items.reduce(0) { $0 + $1.size })
        XCTAssertEqual(listing(), [])
        let stored = try JournalReader.load(id: outcome.journal.id, from: historyDir)
        XCTAssertEqual(stored.kind, .trash)
        XCTAssertEqual(stored.state, .done)
        let removals = try XCTUnwrap(stored.removals)
        XCTAssertEqual(removals.map { ($0.original as NSString).lastPathComponent }, ["a.txt", "b.txt", "c.txt"])
        for entry in removals {
            XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(entry.trashed)))
        }
    }

    /// Review Focus 1: a file replaced since the summary is not removed in its place.
    func testAFileReplacedAfterThePlanIsNotTrashed() async throws {
        let items = try make(["a.txt", "b.txt"])
        let replaced = root.appendingPathComponent("a.txt")
        try FileManager.default.removeItem(at: replaced)
        try Data("contents of a.txt".utf8).write(to: replaced) // same size, new file
        let outcome = await executor.trash(items)
        XCTAssertEqual(outcome.done, 1)
        XCTAssertEqual(names(outcome.failures), ["a.txt"])
        XCTAssertEqual(listing(), ["a.txt"])
    }

    func testAFileEditedAfterThePlanIsNotTrashed() async throws {
        let items = try make(["a.txt"])
        let handle = try FileHandle(forWritingTo: items[0].url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more".utf8))
        try handle.close()
        let outcome = await executor.trash(items)
        XCTAssertEqual(outcome.done, 0)
        XCTAssertEqual(listing(), ["a.txt"])
    }

    /// Review Focus 5: files removed outside the app are reported, and the rest still go.
    func testAFileDeletedMeanwhileIsReportedAndTheRestStillGo() async throws {
        let items = try make(["a.txt", "b.txt", "c.txt"])
        try FileManager.default.removeItem(at: items[1].url)
        let outcome = await executor.trash(items)
        XCTAssertEqual(outcome.done, 2)
        XCTAssertEqual(names(outcome.failures), ["b.txt"])
        XCTAssertEqual(listing(), [])
    }

    func testProtectedFilesAreRefusedOneByOne() async throws {
        let items = try make(["a.txt"])
        let guarded = RemovalExecutor(writer: writer, operations: FileOperations(protected: ProtectedPaths(rules: [
            PathRule(path: root.path, kind: .deny),
        ])))
        let outcome = await guarded.trash(items)
        XCTAssertEqual(outcome.done, 0)
        XCTAssertTrue(outcome.failures[0].message.contains("protected"))
        XCTAssertEqual(listing(), ["a.txt"])
    }

    /// Review Focus 2: stopping in the middle leaves a record of what is in the Trash and where.
    func testAnInterruptedRemovalKeepsWhatWasTrashed() throws {
        let entries = ["/x/a", "/x/b", "/x/c"].map { RemovalEntry(original: $0, size: 1) }
        let journal = Journal(kind: .trash, removals: entries)
        try writer.write(journal)
        try writer.recordRemoval(journal.id, index: 0, trashed: "/Users/me/.Trash/a \"quoted\"\nname")
        let loaded = try JournalReader.load(id: journal.id, from: historyDir)
        XCTAssertEqual(loaded.state, .running)
        XCTAssertEqual(loaded.removals?.map(\.trashed), ["/Users/me/.Trash/a \"quoted\"\nname", nil, nil])
    }

    func testRestorePutsFilesBackAndRecordsIt() async throws {
        let trashed = await executor.trash(try make(["a.txt", "b.txt"]))
        let items = Restore.plan(trashed.journal)
        XCTAssertEqual(items.map(\.problem), [nil, nil])
        let restored = await executor.restore(items, of: trashed.journal)
        XCTAssertEqual(restored.done, 2)
        XCTAssertEqual(listing(), ["a.txt", "b.txt"])
        XCTAssertEqual(restored.journal.kind, .restore)
        XCTAssertEqual(restored.journal.undoOf, trashed.journal.id)
        let source = try JournalReader.load(id: trashed.journal.id, from: historyDir)
        XCTAssertEqual(source.removals?.map(\.restored), [true, true])
        XCTAssertTrue(Restore.plan(source).isEmpty, "nothing left to restore")
    }

    /// Review Focus 3: a name taken since is never overwritten; a file gone from the Trash is listed.
    func testRestorePlanMarksTakenNamesAndItemsGoneFromTheTrash() async throws {
        let trashed = await executor.trash(try make(["a.txt", "b.txt"]))
        try Data("new a".utf8).write(to: root.appendingPathComponent("a.txt"))
        try FileManager.default.removeItem(atPath: try XCTUnwrap(trashed.journal.removals?[1].trashed))
        let items = Restore.plan(trashed.journal)
        XCTAssertTrue(try XCTUnwrap(items[0].problem).contains("Another item"))
        XCTAssertTrue(try XCTUnwrap(items[1].problem).contains("no longer in the Trash"))
        // Even if the name is taken after the plan, the restore doesn't overwrite it.
        let clean = Restore.plan(trashed.journal).map { RestoreItem(index: $0.index, original: $0.original,
                                                                    trashed: $0.trashed, problem: nil) }
        let outcome = await executor.restore(clean, of: trashed.journal)
        XCTAssertEqual(outcome.done, 0)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8), "new a")
    }

    func testPermanentDeleteIsRecordedAndHasNothingToRestore() async throws {
        let outcome = await executor.deletePermanently(try make(["a.txt"]))
        XCTAssertEqual(outcome.done, 1)
        XCTAssertEqual(listing(), [])
        let stored = try JournalReader.load(id: outcome.journal.id, from: historyDir)
        XCTAssertEqual(stored.kind, .permanentDelete)
        XCTAssertEqual(stored.removals?.map(\.removed), [true])
        XCTAssertTrue(Restore.plan(stored).isEmpty)
    }

    func testRenameJournalsHaveNoRemovals() async throws {
        let item = try make(["a.txt"])[0]
        let outcome = await RenameExecutor(writer: writer).execute([RenameProposal(item: item, newName: "b.txt", status: .ok)])
        XCTAssertNil(try JournalReader.load(id: outcome.journal.id, from: historyDir).removals)
    }

    // MARK: Review fixes

    func testATrashOfWhichNothingWentIsRecordedAsFailed() async throws {
        let items = try make(["a.txt", "b.txt"])
        for item in items { try FileManager.default.removeItem(at: item.url) }
        let outcome = await executor.trash(items)
        XCTAssertEqual(outcome.done, 0)
        XCTAssertEqual(outcome.journal.state, .failed)
        XCTAssertEqual(try JournalReader.load(id: outcome.journal.id, from: historyDir).state, .failed)
    }

    func testATrashOfWhichSomeWentIsDoneWithItsFailures() async throws {
        let items = try make(["a.txt", "b.txt"])
        try FileManager.default.removeItem(at: items[1].url)
        let outcome = await executor.trash(items)
        XCTAssertEqual(outcome.journal.state, .done)
        XCTAssertEqual(outcome.journal.completedRemovals, 1)
        XCTAssertEqual(names(outcome.failures), ["b.txt"])
    }

    /// When the history can't be updated, every file not tried yet is reported on its own.
    func testFilesNotTriedAfterAHistoryErrorAreEachReported() {
        let failures = RemovalExecutor.notAttempted(["/x/c.txt", "/x/d.txt"])
        XCTAssertEqual(names(failures), ["c.txt", "d.txt"])
        XCTAssertTrue(failures.allSatisfy { $0.message.contains("left as it is") })
    }

    /// Files that were removed are never counted as failures. When the history can't be saved at the
    /// end, the user is warned separately (History may not know where the files went).
    func testAHistoryThatCantBeSavedIsAWarningNotAFailure() {
        XCTAssertNil(RemovalExecutor.historyWarning(saved: true, kind: .trash, handled: ["/x/a.txt"]))
        let trashed = RemovalExecutor.historyWarning(saved: false, kind: .trash, handled: ["“a.txt”", "“b.txt”"])
        XCTAssertEqual(trashed?.contains("where the files went"), true)
        XCTAssertEqual(trashed?.contains("“a.txt”, “b.txt”"), true, "the files are named: \(trashed ?? "")")
        let many = RemovalExecutor.historyWarning(saved: false, kind: .trash, handled: (1...7).map { "“\($0).txt”" })
        XCTAssertEqual(many?.contains("and 4 more"), true, many ?? "")
        XCTAssertEqual(RemovalExecutor.historyWarning(saved: false, kind: .restore, handled: ["“a.txt”"])?.contains("in the Trash"), true)
        let deleted = RemovalExecutor.historyWarning(saved: false, kind: .permanentDelete, handled: ["“a.txt”"])
        XCTAssertEqual(deleted?.contains("were deleted"), true, deleted ?? "")
    }

    /// Trashed files are named as they were, and as they are called in the Trash when it renamed them.
    func testTrashedFilesAreNamedAsBeforeAndAsInTheTrash() {
        var journal = Journal(kind: .trash, removals: [RemovalEntry(original: "/x/report.pdf", size: 1),
                                                       RemovalEntry(original: "/x/notes.txt", size: 1)])
        journal.removals?[0].trashed = "/Users/me/.Trash/report 2.pdf"
        journal.removals?[1].trashed = "/Users/me/.Trash/notes.txt"
        XCTAssertEqual(journal.handledNames, ["“report.pdf” (in the Trash as “report 2.pdf”)", "“notes.txt”"])
    }

    func testARestoreThatPutNothingBackIsRecordedAsFailed() async throws {
        let items = try make(["a.txt"])
        let trashed = await executor.trash(items)
        try Data("new".utf8).write(to: items[0].url) // the name is taken again
        let plan = Restore.plan(trashed.journal).map { item in
            RestoreItem(index: item.index, original: item.original, trashed: item.trashed, identity: item.identity, problem: nil)
        }
        let outcome = await executor.restore(plan, of: trashed.journal)
        XCTAssertEqual(outcome.done, 0)
        XCTAssertEqual(outcome.journal.state, .failed)
    }

    /// A restore that stopped half way still tells its trash journal which files are back.
    func testRestoresAreFoldedIntoTheirTrashJournal() {
        let entries = [RemovalEntry(original: "/x/a.txt", size: 1, identity: nil, trashed: "/T/a.txt"),
                       RemovalEntry(original: "/x/b.txt", size: 1, identity: nil, trashed: "/T/b.txt")]
        let trash = Journal(kind: .trash, removals: entries)
        var back = RemovalEntry(original: "/x/a.txt", size: 1, identity: nil, trashed: "/T/a.txt")
        back.restored = true
        let interrupted = Journal(kind: .restore, undoOf: trash.id, removals: [back]) // still running
        let failed = Journal(kind: .restore, undoOf: trash.id,
                             removals: [RemovalEntry(original: "/x/b.txt", size: 1, identity: nil, trashed: "/T/b.txt")])
        let merged = trash.mergingRestores([interrupted, failed])
        XCTAssertEqual(merged.removals?.map(\.restored), [true, false])
        XCTAssertEqual(merged.restoredCount, 1)
    }
}
