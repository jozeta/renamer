import XCTest
import FileCore
import RenameEngine
import History
@testable import Renamer

@MainActor
final class RenamerModelTests: XCTestCase {
    private var base: URL!
    private var folder: URL!
    private var files: FileListModel!
    private var settings: AppSettings!
    private var history: HistoryModel!
    private var renamer: RenamerModel!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-ui-\(UUID().uuidString)")
        folder = base.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "renamer-tests-\(UUID().uuidString)"))
        settings = AppSettings(defaults: defaults)
        // Temporary folders live under /private, which the default rules protect.
        settings.protectedRules = []
        files = FileListModel()
        history = HistoryModel(store: HistoryStore(directory: base.appendingPathComponent("history")), files: files)
        renamer = RenamerModel(files: files, settings: settings, history: history)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func make(_ names: [String]) async {
        for name in names {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data(name.utf8))
        }
        files.add([folder], options: ScanOptions())
        let deadline = Date().addingTimeInterval(10)
        while files.isScanning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func listing() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func step(_ kind: RenameStep.Kind) -> RenameStep { RenameStep(kind: kind) }

    /// While a scan adds batches, the preview is asked for again and again; only one computation
    /// runs at a time and the last one matches the final inputs.
    func testPreviewsNeverRunSideBySide() async {
        await make((0..<10_000).map { "file \($0).txt" })
        renamer.pipeline = Pipeline(steps: [step(.replace(find: "file", with: "f", occurrence: .all, caseSensitive: true))])
        await renamer.settle()
        for _ in 0..<12 {
            renamer.inputsChanged() // as each scan batch does
            try? await Task.sleep(for: .milliseconds(60))
        }
        await renamer.settle()
        XCTAssertEqual(renamer.previewGauge.highest, 1)
        XCTAssertEqual(renamer.proposals.count, 10_000)
        XCTAssertTrue(renamer.proposals.allSatisfy { $0.newName.hasPrefix("f ") })
    }

    func testChangingThePipelineUpdatesTheProposals() async {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        await renamer.settle()
        XCTAssertEqual(renamer.proposals.map(\.newName).sorted(), ["A.txt", "B.txt"])
        XCTAssertEqual(renamer.counts.changed, 2)
        XCTAssertTrue(renamer.canRename)
    }

    func testAConditionLimitsTheStepInThePreview() async {
        await make(["a.txt", "b.md"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        await renamer.settle()
        renamer.pipeline.steps[0].condition = StepCondition(criteria: [Criterion(test: .extensions(["md"]))])
        await renamer.settle()
        XCTAssertEqual(renamer.proposals.map(\.newName).sorted(), ["B.md", "a.txt"])
        XCTAssertEqual(renamer.counts.changed, 1)
    }

    func testRenameRenamesOnDiskAndUpdatesTheList() async {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        let outcome = await renamer.rename(selectedOnly: nil)
        XCTAssertEqual(outcome.renamed, 2)
        XCTAssertEqual(listing(), ["A.txt", "B.txt"])
        XCTAssertEqual(files.items.map(\.name).sorted(), ["A.txt", "B.txt"])
        await renamer.settle()
        XCTAssertEqual(renamer.counts.changed, 0, "already upper case now")
        XCTAssertEqual(renamer.counts.unchanged, 2)
    }

    func testErrorRowsAreNeverRenamed() async {
        await make(["a.txt", "c.txt", "d.txt"])
        // a → c collides with c.txt, which stays; d → e is fine.
        renamer.pipeline = Pipeline(steps: [
            step(.replace(find: "a", with: "c", occurrence: .all, caseSensitive: true)),
            step(.replace(find: "d", with: "e", occurrence: .all, caseSensitive: true)),
        ])
        await renamer.settle()
        XCTAssertEqual(renamer.counts.errors, 1)
        let plan = await renamer.plan(selectedOnly: nil)
        XCTAssertEqual(plan.changes.map(\.newName), ["e.txt"])
        XCTAssertEqual(plan.skipped.map(\.item.name), ["a.txt"])
        _ = await renamer.rename(selectedOnly: nil)
        XCTAssertEqual(listing(), ["a.txt", "c.txt", "e.txt"])
    }

    func testRenameSelectedOnlyLeavesTheRest() async {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        let onlyA = Set(files.items.filter { $0.name == "a.txt" }.map(\.id))
        _ = await renamer.rename(selectedOnly: onlyA)
        XCTAssertEqual(listing(), ["A.txt", "b.txt"])
    }

    func testCollisionFixesAreShownAndWorkedOutAgainForSelectedRows() async {
        await make(["a.txt", "b.txt", "c.txt"])
        renamer.pipeline = Pipeline(steps: [step(.template("x"))], collisions: .parenthesised)
        await renamer.settle()
        XCTAssertEqual(renamer.proposals.map(\.newName).sorted(), ["x (2).txt", "x (3).txt", "x.txt"])
        XCTAssertEqual(renamer.counts.errors, 0)
        // Only "c.txt" is renamed: alone it can take "x.txt".
        let onlyC = Set(files.items.filter { $0.name == "c.txt" }.map(\.id))
        let plan = await renamer.plan(selectedOnly: onlyC)
        XCTAssertEqual(plan.changes.map(\.newName), ["x.txt"])
        _ = await renamer.rename(plan)
        XCTAssertEqual(listing(), ["a.txt", "b.txt", "x.txt"])
    }

    func testSelectedSwapPartnerLeftOutIsAnError() async {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.template("{counter:0}"))])
        // In the full batch a→1 and b→2: fine. Now make a swap: a→b, b→a.
        renamer.pipeline = Pipeline(steps: [
            step(.replace(find: "a", with: "x", occurrence: .all, caseSensitive: true)),
            step(.replace(find: "b", with: "a", occurrence: .all, caseSensitive: true)),
            step(.replace(find: "x", with: "b", occurrence: .all, caseSensitive: true)),
        ])
        await renamer.settle()
        XCTAssertEqual(renamer.counts.changed, 2)
        let onlyA = Set(files.items.filter { $0.name == "a.txt" }.map(\.id))
        let plan = await renamer.plan(selectedOnly: onlyA)
        XCTAssertTrue(plan.changes.isEmpty, "a → b alone would hit b.txt, which stays")
        XCTAssertEqual(plan.skipped.count, 1)
    }

    func testHistoryListsTheRenameAndUndoRestoresTheNames() async {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        _ = await renamer.rename(selectedOnly: nil)
        XCTAssertEqual(history.journals.count, 1)
        let journal = history.journals[0]
        XCTAssertTrue(history.canUndo(journal))
        XCTAssertEqual(history.lastUndoableRename?.id, journal.id)
        let request = await history.undoPlan(for: journal)
        XCTAssertEqual(request.items.count, 2)
        defer {
            XCTAssertFalse(history.canUndo(journal), "an operation is undone once")
            XCTAssertNil(history.lastUndoableRename)
        }
        let undone = await history.undo(request)
        XCTAssertEqual(undone.renamed, 2)
        XCTAssertEqual(listing(), ["a.txt", "b.txt"])
        XCTAssertEqual(files.items.map(\.name).sorted(), ["a.txt", "b.txt"])
        XCTAssertEqual(history.journals.count, 2)
        XCTAssertEqual(history.journals.first?.kind, .undo)
    }

    func testPipelineIsRemembered() async {
        renamer.pipeline = Pipeline(steps: [step(.trim)])
        let again = RenamerModel(files: files, settings: settings, history: history)
        XCTAssertEqual(again.pipeline, renamer.pipeline)
    }

    /// Review finding: the undo runs the plan the user confirmed, not one worked out again later.
    func testUndoRunsTheConfirmedPlan() async throws {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        _ = await renamer.rename(selectedOnly: nil)
        let request = await history.undoPlan(for: history.journals[0])
        XCTAssertTrue(request.items.allSatisfy { $0.problem == nil })
        // After the user saw the list, A.txt went away. A fresh plan would quietly move only B.txt back.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("A.txt"))
        let outcome = await history.undo(request)
        XCTAssertEqual(outcome.renamed, 0)
        XCTAssertEqual(listing(), ["B.txt"], "nothing moved")
    }

    /// Review finding: a rename still running in this session is not an interrupted one.
    func testOnlyJournalsFromBeforeLaunchCountAsInterrupted() async throws {
        let writer = JournalWriter(directory: history.store.directory)
        let live = Journal(kind: .rename, entries: [RenameEntry(original: "/x/a", temporary: "/x/.t", final: "/x/b")])
        let old = Journal(created: Date(timeIntervalSinceNow: -3600), kind: .rename,
                          entries: [RenameEntry(original: "/x/c", temporary: "/x/.u", final: "/x/d")])
        try writer.write(live)
        try writer.write(old)
        await history.reload()
        XCTAssertEqual(history.unfinished.map(\.id), [old.id])
    }

    /// An interrupted removal is listed in History with what reached the Trash; it is not a rename to roll back.
    func testAnInterruptedRemovalIsNotOfferedAsARenameRecovery() async throws {
        let writer = JournalWriter(directory: history.store.directory)
        let removal = Journal(created: Date(timeIntervalSinceNow: -3600), kind: .trash,
                              removals: [RemovalEntry(original: "/x/a", size: 1)])
        try writer.write(removal)
        await history.reload()
        XCTAssertTrue(history.unfinished.isEmpty)
        XCTAssertEqual(history.journals.map(\.id), [removal.id])
    }

    func testAFailedRenameWithStuckItemsCanBeUndone() {
        var stuck = Journal(kind: .rename, entries: [RenameEntry(original: "/x/a", temporary: "/x/.t", final: "/x/b")])
        stuck.state = .failed
        XCTAssertFalse(history.canUndo(stuck), "nothing is at its new name")
        stuck.completedPhase1 = [0]
        stuck.completedPhase2 = [0]
        XCTAssertTrue(history.canUndo(stuck))
    }
}
