import XCTest
import FileCore
import RenameEngine
@testable import History

/// Fails the n-th move (1-based); every other move goes to the file system.
final class FailingMover: Mover, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let failAt: Int

    init(failAt: Int) { self.failAt = failAt }

    func move(_ source: String, _ target: String) -> String? {
        lock.lock()
        count += 1
        let current = count
        lock.unlock()
        if current == failAt { return "Injected failure" }
        return SystemMover().move(source, target)
    }
}

final class RenameExecutorTests: XCTestCase {
    private var root: URL!
    private var historyDir: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-exec-\(UUID().uuidString)")
        root = base.appendingPathComponent("files")
        historyDir = base.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    /// Each file holds its own name, so we can tell afterwards which content ended up where.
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

    private func content(_ name: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(name))).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    private func executor(_ mover: any Mover = SystemMover()) -> RenameExecutor {
        RenameExecutor(writer: JournalWriter(directory: historyDir), mover: mover)
    }

    private func proposals(_ items: [FileItem], _ names: [String]) -> [RenameProposal] {
        zip(items, names).map { RenameProposal(item: $0, newName: $1, status: .ok) }
    }

    func testRenamesABatch() async throws {
        let items = try make(["a.txt", "b.txt", "c.txt"])
        let outcome = await executor().execute(proposals(items, ["1.txt", "2.txt", "3.txt"]))
        XCTAssertEqual(outcome.renamed, 3)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertEqual(listing(), ["1.txt", "2.txt", "3.txt"])
        XCTAssertEqual(content("1.txt"), "a.txt")
        XCTAssertEqual(outcome.journal.state, .done)
    }

    func testSwapsTwoNames() async throws {
        let items = try make(["a.txt", "b.txt"])
        let outcome = await executor().execute(proposals(items, ["b.txt", "a.txt"]))
        XCTAssertEqual(outcome.renamed, 2)
        XCTAssertEqual(content("a.txt"), "b.txt")
        XCTAssertEqual(content("b.txt"), "a.txt")
    }

    func testRotatesThreeNames() async throws {
        let items = try make(["a", "b", "c"])
        _ = await executor().execute(proposals(items, ["b", "c", "a"]))
        XCTAssertEqual([content("a"), content("b"), content("c")], ["c", "a", "b"])
    }

    func testCaseAndNormalizationOnlyRenames() async throws {
        let items = try make(["x.txt", "Ma\u{308}rta.txt"])
        _ = await executor().execute(proposals(items, ["X.txt", "M\u{E4}rta.txt"]))
        let scalars = Set(listing().map { Array($0.unicodeScalars) })
        XCTAssertEqual(scalars, Set(["M\u{E4}rta.txt", "X.txt"].map { Array($0.unicodeScalars) }))
    }

    func testFailureInPhaseTwoRollsEverythingBack() async throws {
        let items = try make(["a.txt", "b.txt", "c.txt"])
        // Moves 1–3 are phase 1 (to temporary names); move 5 is the second of phase 2.
        let outcome = await executor(FailingMover(failAt: 5)).execute(proposals(items, ["b.txt", "c.txt", "a.txt"]))
        XCTAssertEqual(outcome.renamed, 0)
        XCTAssertEqual(outcome.journal.state, .rolledBack)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertEqual(listing(), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual([content("a.txt"), content("b.txt"), content("c.txt")], ["a.txt", "b.txt", "c.txt"])
    }

    func testFailureInPhaseOneRollsBack() async throws {
        let items = try make(["a.txt", "b.txt"])
        let outcome = await executor(FailingMover(failAt: 2)).execute(proposals(items, ["x.txt", "y.txt"]))
        XCTAssertEqual(outcome.journal.state, .rolledBack)
        XCTAssertEqual(listing(), ["a.txt", "b.txt"])
    }

    func testOnlyOkProposalsAreRenamed() async throws {
        let items = try make(["a.txt", "b.txt"])
        var batch = proposals(items, ["x.txt", "y.txt"])
        batch[1].status = .error("no")
        let outcome = await executor().execute(batch)
        XCTAssertEqual(outcome.renamed, 1)
        XCTAssertEqual(listing(), ["b.txt", "x.txt"])
    }

    func testJournalIsOnDiskAndComplete() async throws {
        let items = try make(["a.txt", "b.txt"])
        let outcome = await executor().execute(proposals(items, ["x.txt", "y.txt"]))
        let loaded = try XCTUnwrap(JournalReader.load(id: outcome.journal.id, from: historyDir))
        XCTAssertEqual(loaded.state, .done)
        XCTAssertEqual(loaded.entries.count, 2)
        XCTAssertEqual(loaded.completedPhase1, [0, 1])
        XCTAssertEqual(loaded.completedPhase2, [0, 1])
        XCTAssertEqual(loaded.entries.map { ($0.original as NSString).lastPathComponent }, ["a.txt", "b.txt"])
    }

    func testEmptyBatchWritesNothing() async {
        let outcome = await executor().execute([])
        XCTAssertEqual(outcome.renamed, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyDir.path))
    }
}
