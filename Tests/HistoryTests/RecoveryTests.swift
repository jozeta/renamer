import XCTest
import FileCore
import RenameEngine
@testable import History

/// Review findings: recovery and undo must go by where each item really is, not only by the journal.
final class RecoveryTests: XCTestCase {
    private var root: URL!
    private var historyDir: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-recovery-\(UUID().uuidString)")
        root = base.appendingPathComponent("files")
        historyDir = base.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    private func listing() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    private func make(_ names: [String]) throws -> [FileItem] {
        try names.map { name in
            let url = root.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            return try FileItem.load(url)
        }
    }

    private func rename(_ items: [FileItem], to names: [String]) async -> RenameOutcome {
        let executor = RenameExecutor(writer: JournalWriter(directory: historyDir))
        return await executor.execute(zip(items, names).map { RenameProposal(item: $0, newName: $1, status: .ok) })
    }

    /// A journal for a, b, c (with identities, as the executor writes them), saved before any move.
    private func journal() throws -> Journal {
        _ = try make(["a.txt", "b.txt", "c.txt"])
        let base = root.path + "/"
        let journal = Journal(kind: .rename, entries: ["a", "b", "c"].enumerated().map { index, name in
            RenameEntry(original: base + "\(name).txt", temporary: base + ".renamer-test-\(index)",
                        final: base + "\(name)-new.txt", identity: FileIdentity.of(base + "\(name).txt"))
        })
        try JournalWriter(directory: historyDir).write(journal)
        return journal
    }

    /// Moves an entry and records it, as the executor does.
    private func move(_ journal: Journal, _ index: Int, phase: Int, record: Bool) throws {
        let entry = journal.entries[index]
        let (source, target) = phase == 1 ? (entry.original, entry.temporary) : (entry.temporary, entry.final)
        XCTAssertNil(SystemMover().move(source, target))
        let writer = JournalWriter(directory: historyDir)
        if record { try writer.recordProgress(journal.id, phase: phase, index: index) }
        writer.close(journal.id)
    }

    private func reloaded() throws -> Journal {
        try XCTUnwrap(HistoryStore(directory: historyDir).unfinished().first)
    }

    func testTheExecutorRecordsEachItemsIdentity() async throws {
        let items = try make(["a.txt"])
        let identity = FileIdentity.of(items[0].url.path)
        let outcome = await rename(items, to: ["b.txt"])
        XCTAssertNotNil(identity)
        XCTAssertEqual(outcome.journal.entries.first?.identity, identity)
    }

    func testRollBackFindsAMoveThatWasNotRecordedYet() throws {
        let start = try journal()
        try move(start, 0, phase: 1, record: true)
        try move(start, 1, phase: 1, record: false) // the crash came between the move and its progress line
        let recovered = Recovery.rollBack(try reloaded(), writer: JournalWriter(directory: historyDir))
        XCTAssertEqual(recovered.state, .rolledBack)
        XCTAssertEqual(listing(), ["a.txt", "b.txt", "c.txt"])
    }

    func testRollBackFindsAnUnrecordedSecondPhaseMove() throws {
        let start = try journal()
        for index in 0..<3 { try move(start, index, phase: 1, record: true) }
        try move(start, 0, phase: 2, record: false)
        let recovered = Recovery.rollBack(try reloaded(), writer: JournalWriter(directory: historyDir))
        XCTAssertEqual(recovered.state, .rolledBack)
        XCTAssertEqual(listing(), ["a.txt", "b.txt", "c.txt"])
    }

    func testFinishFindsAMoveThatWasNotRecordedYet() throws {
        let start = try journal()
        try move(start, 0, phase: 1, record: false)
        let recovered = Recovery.finish(try reloaded(), writer: JournalWriter(directory: historyDir))
        XCTAssertEqual(recovered.state, .done)
        XCTAssertEqual(listing(), ["a-new.txt", "b-new.txt", "c-new.txt"])
    }

    func testUndoLeavesADifferentItemWithTheSameNameAlone() async throws {
        let outcome = await rename(try make(["IMG_1.jpg"]), to: ["Holiday.jpg"])
        let holiday = root.appendingPathComponent("Holiday.jpg")
        try FileManager.default.removeItem(at: holiday)
        try Data("another photo".utf8).write(to: holiday)
        let items = Undo.plan(outcome.journal)
        XCTAssertNotNil(items.first?.problem)
    }

    func testUndoDoesNotCountOnItemsThatAreBlockedThemselves() async throws {
        // p→q and q→r, then an unrelated file appears at p: neither item can go back.
        let outcome = await rename(try make(["p.txt", "q.txt"]), to: ["q.txt", "r.txt"])
        try Data("stranger".utf8).write(to: root.appendingPathComponent("p.txt"))
        let items = Undo.plan(outcome.journal)
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.problem != nil }, "\(items.map(\.problem))")
    }

    func testLoadingReturnsTheUnreadableFilesWithTheJournals() async throws {
        _ = await rename(try make(["a.txt"]), to: ["b.txt"])
        try Data("not json".utf8).write(to: historyDir.appendingPathComponent("broken.json"))
        let loaded = HistoryStore(directory: historyDir).load()
        XCTAssertEqual(loaded.journals.count, 1)
        XCTAssertEqual(loaded.problems.map(\.lastPathComponent), ["broken.json"])
    }

    func testPruneKeepsJournalsOfItemsThatAreStuck() throws {
        var stuck = Journal(created: Date(timeIntervalSinceNow: -400 * 86_400), kind: .rename, entries: [])
        stuck.state = .failed
        try JournalWriter(directory: historyDir).write(stuck)
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90)
        XCTAssertEqual(store.all().map(\.id), [stuck.id])
    }

    /// An interrupted trash is never recovered (History shows what went where), so it ages out. A
    /// failed rename is kept even after an undo: the undo may not have reached an item left at a
    /// temporary name, and this journal is the only record of it.
    func testPruneRemovesInterruptedRemovalsButKeepsFailedRenames() throws {
        let old = Date(timeIntervalSinceNow: -400 * 86_400)
        let writer = JournalWriter(directory: historyDir)
        var failed = Journal(created: old, kind: .rename, entries: [])
        failed.state = .failed
        var undo = Journal(created: old, kind: .undo, undoOf: failed.id, entries: [])
        undo.state = .done
        let interrupted = Journal(created: old, kind: .trash, removals: []) // still .running
        for journal in [failed, undo, interrupted] { try writer.write(journal) }
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90)
        // The undo is kept with it, or the failed rename would look not undone (and undoable) again.
        XCTAssertEqual(Set(store.all().map(\.id)), [failed.id, undo.id])
    }

    /// A failed undo is kept, and so is the rename it undid (only it records the original names).
    func testPruneKeepsTheRenameAFailedUndoUndid() throws {
        let old = Date(timeIntervalSinceNow: -400 * 86_400)
        var rename = Journal(created: old, kind: .rename, entries: [])
        rename.state = .done
        var undo = Journal(created: old, kind: .undo, undoOf: rename.id, entries: [])
        undo.state = .failed
        let writer = JournalWriter(directory: historyDir)
        for journal in [rename, undo] { try writer.write(journal) }
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90)
        XCTAssertEqual(Set(store.all().map(\.id)), [rename.id, undo.id])
    }

    /// A failed redo keeps the whole chain back to the original rename, and that rename's other undos.
    func testPruneFollowsTheChainBackOverSeveralSteps() throws {
        let old = Date(timeIntervalSinceNow: -400 * 86_400)
        var rename = Journal(created: old, kind: .rename, entries: [])
        rename.state = .done
        var undo = Journal(created: old, kind: .undo, undoOf: rename.id, entries: [])
        undo.state = .done
        var redo = Journal(created: old, kind: .undo, undoOf: undo.id, entries: [])
        redo.state = .failed
        var other = Journal(created: old, kind: .undo, undoOf: rename.id, entries: [])
        other.state = .done
        var unrelated = Journal(created: old, kind: .rename, entries: [])
        unrelated.state = .done
        let writer = JournalWriter(directory: historyDir)
        for journal in [rename, undo, redo, other, unrelated] { try writer.write(journal) }
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90)
        XCTAssertEqual(Set(store.all().map(\.id)), [rename.id, undo.id, redo.id, other.id])
    }

    /// The whole chain is kept: a redo (an undo of the undo) too, or the undo would look undoable again.
    func testPruneKeepsTheUndoChainOfAKeptRename() throws {
        let old = Date(timeIntervalSinceNow: -400 * 86_400)
        var failed = Journal(created: old, kind: .rename, entries: [])
        failed.state = .failed
        var undo = Journal(created: old, kind: .undo, undoOf: failed.id, entries: [])
        undo.state = .done
        var redo = Journal(created: old, kind: .undo, undoOf: undo.id, entries: [])
        redo.state = .done
        let writer = JournalWriter(directory: historyDir)
        for journal in [failed, undo, redo] { try writer.write(journal) }
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90)
        XCTAssertEqual(Set(store.all().map(\.id)), [failed.id, undo.id, redo.id])
    }

    func testOnlyFailedRenamesNeedAttention() {
        var rename = Journal(kind: .rename, entries: [])
        var trash = Journal(kind: .trash, removals: [])
        rename.state = .failed
        trash.state = .failed
        XCTAssertTrue(rename.needsAttention)
        XCTAssertFalse(trash.needsAttention)
        rename.state = .done
        XCTAssertFalse(rename.needsAttention)
    }

    /// A trash that removed nothing left nothing stuck, so it ages out like a finished one.
    func testPruneRemovesOldFailedRemovals() throws {
        var nothingRemoved = Journal(created: Date(timeIntervalSinceNow: -400 * 86_400), kind: .trash, removals: [])
        nothingRemoved.state = .failed
        try JournalWriter(directory: historyDir).write(nothingRemoved)
        let store = HistoryStore(directory: historyDir)
        store.prune(olderThan: 90)
        XCTAssertEqual(store.all().map(\.id), [])
    }
}
