import XCTest
import FileCore
import RenameEngine
@testable import History

final class HistoryStoreTests: XCTestCase {
    private var root: URL!
    private var historyDir: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-history-\(UUID().uuidString)")
        root = base.appendingPathComponent("files")
        historyDir = base.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    private func make(_ names: [String]) throws -> [FileItem] {
        try names.map { name in
            let url = root.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            return try FileItem.load(url)
        }
    }

    private func listing() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    private func rename(_ items: [FileItem], to names: [String]) async -> RenameOutcome {
        let executor = RenameExecutor(writer: JournalWriter(directory: historyDir))
        return await executor.execute(zip(items, names).map { RenameProposal(item: $0, newName: $1, status: .ok) })
    }

    func testListsNewestFirstAndSkipsCorruptFiles() async throws {
        let first = await rename(try make(["a.txt"]), to: ["b.txt"])
        let second = await rename(try make(["c.txt"]), to: ["d.txt"])
        try Data("not json".utf8).write(to: historyDir.appendingPathComponent("broken.json"))
        let loaded = HistoryStore(directory: historyDir).load()
        XCTAssertEqual(loaded.journals.map(\.id), [second.journal.id, first.journal.id])
        XCTAssertEqual(loaded.problems.count, 1)
    }

    func testPruneRemovesOnlyOldFinishedJournals() async throws {
        let outcome = await rename(try make(["a.txt"]), to: ["b.txt"])
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90, now: Date())
        XCTAssertEqual(store.all().count, 1)
        store.prune(olderThan: 90, now: Date().addingTimeInterval(91 * 86_400))
        XCTAssertTrue(store.all().isEmpty)
        let file = historyDir.appendingPathComponent("\(outcome.journal.id.uuidString).json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testUndoRestoresTheOriginalNames() async throws {
        let outcome = await rename(try make(["a.txt", "b.txt"]), to: ["b.txt", "a.txt"])
        let items = Undo.plan(outcome.journal)
        XCTAssertTrue(items.allSatisfy { $0.problem == nil })
        let executor = RenameExecutor(writer: JournalWriter(directory: historyDir))
        let undone = await executor.undo(items, of: outcome.journal)
        XCTAssertEqual(undone.renamed, 2)
        XCTAssertEqual(undone.journal.kind, .undo)
        XCTAssertEqual(undone.journal.undoOf, outcome.journal.id)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8), "a.txt")
    }

    func testUndoSkipsItemsThatMovedOrWhoseNameIsTaken() async throws {
        let outcome = await rename(try make(["a.txt", "b.txt"]), to: ["x.txt", "y.txt"])
        try FileManager.default.removeItem(at: root.appendingPathComponent("x.txt"))
        try Data("new".utf8).write(to: root.appendingPathComponent("b.txt"))
        let items = Undo.plan(outcome.journal)
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.problem != nil })
    }

    func testUndoStopsWhenAnItemWasReplacedAfterThePlan() async throws {
        let outcome = await rename(try make(["a.txt", "b.txt"]), to: ["x.txt", "y.txt"])
        let items = Undo.plan(outcome.journal)
        XCTAssertTrue(items.allSatisfy { $0.problem == nil })
        // Saved over while the undo sheet was open: a new file under the same name.
        let replaced = root.appendingPathComponent("x.txt")
        try FileManager.default.removeItem(at: replaced)
        try Data("new document".utf8).write(to: replaced)
        let undone = await RenameExecutor(writer: JournalWriter(directory: historyDir)).undo(items, of: outcome.journal)
        XCTAssertEqual(undone.renamed, 0, "all or nothing")
        XCTAssertEqual(undone.failures.map { ($0.path as NSString).lastPathComponent }, ["x.txt"])
        XCTAssertEqual(listing(), ["x.txt", "y.txt"])
        XCTAssertEqual(try String(contentsOf: replaced, encoding: .utf8), "new document")
    }

    func testUndoAfterTheVolumeCameBackWithAnotherDeviceNumber() async throws {
        var journal = await rename(try make(["a.txt"]), to: ["x.txt"]).journal
        // A drive plugged in again can get a new device number; the file and its inode are the same.
        let recorded = try XCTUnwrap(journal.entries[0].identity)
        journal.entries[0].identity = FileIdentity(device: recorded.device + 1, inode: recorded.inode)
        XCTAssertEqual(Undo.plan(journal).map(\.problem), [nil])
    }

    func testTheJournalRecordsTheStoredNameNotTheSpellingOfTheURL() async throws {
        let stored = "Caf\u{00E9}.txt" // precomposed (NFC), made with open() so it stays that way
        close(open(root.path + "/" + stored, O_CREAT | O_WRONLY, 0o644))
        // Reached through the decomposed (NFD) spelling, which APFS also finds.
        let item = try FileItem.load(URL(fileURLWithPath: root.path + "/Cafe\u{0301}.txt"))
        let journal = await rename([item], to: ["b.txt"]).journal
        let original = (journal.entries[0].original as NSString).lastPathComponent
        XCTAssertEqual(Array(original.unicodeScalars), Array(stored.unicodeScalars))
    }

    func testUndoOfACaseOnlyRename() async throws {
        let outcome = await rename(try make(["photo.jpg"]), to: ["Photo.jpg"])
        let items = Undo.plan(outcome.journal)
        XCTAssertNil(items.first?.problem, "the original name is the same file, not a different one")
        _ = await RenameExecutor(writer: JournalWriter(directory: historyDir)).undo(items, of: outcome.journal)
        XCTAssertEqual(listing(), ["photo.jpg"])
    }

    // MARK: Crash recovery

    /// A rename that stopped after phase 1 had moved two of three files to their temporary names.
    private func interruptedJournal() throws -> Journal {
        _ = try make(["a.txt", "b.txt", "c.txt"])
        let base = root.path + "/"
        let journal = Journal(kind: .rename, entries: ["a", "b", "c"].enumerated().map { index, name in
            RenameEntry(original: base + "\(name).txt", temporary: base + ".renamer-test-\(index)", final: base + "\(name)-new.txt")
        })
        let writer = JournalWriter(directory: historyDir)
        try writer.write(journal)
        for index in 0..<2 {
            XCTAssertNil(SystemMover().move(journal.entries[index].original, journal.entries[index].temporary))
            try writer.recordProgress(journal.id, phase: 1, index: index)
        }
        writer.close(journal.id)
        return journal
    }

    func testFindsTheInterruptedRename() throws {
        let journal = try interruptedJournal()
        let unfinished = HistoryStore(directory: historyDir).unfinished()
        XCTAssertEqual(unfinished.map(\.id), [journal.id])
        XCTAssertEqual(unfinished.first?.completedPhase1, [0, 1])
    }

    func testRollBackAfterACrashRestoresTheOriginals() throws {
        _ = try interruptedJournal()
        let store = HistoryStore(directory: historyDir)
        let journal = try XCTUnwrap(store.unfinished().first)
        let recovered = Recovery.rollBack(journal, writer: JournalWriter(directory: historyDir))
        XCTAssertEqual(recovered.state, .rolledBack)
        XCTAssertEqual(listing(), ["a.txt", "b.txt", "c.txt"])
        XCTAssertTrue(store.unfinished().isEmpty)
    }

    func testFinishAfterACrashGivesTheNewNames() throws {
        _ = try interruptedJournal()
        let store = HistoryStore(directory: historyDir)
        let journal = try XCTUnwrap(store.unfinished().first)
        let recovered = Recovery.finish(journal, writer: JournalWriter(directory: historyDir))
        XCTAssertEqual(recovered.state, .done)
        XCTAssertEqual(listing(), ["a-new.txt", "b-new.txt", "c-new.txt"])
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a-new.txt"), encoding: .utf8), "a.txt")
        XCTAssertTrue(store.unfinished().isEmpty)
    }
}
