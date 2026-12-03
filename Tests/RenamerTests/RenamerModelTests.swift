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

    func testChangingThePipelineUpdatesTheProposals() async {
        await make(["a.txt", "b.txt"])
        renamer.pipeline = Pipeline(steps: [step(.changeCase(.upper))])
        await renamer.settle()
        XCTAssertEqual(renamer.proposals.map(\.newName).sorted(), ["A.txt", "B.txt"])
        XCTAssertEqual(renamer.counts.changed, 2)
        XCTAssertTrue(renamer.canRename)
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
        XCTAssertEqual(history.undoPlan(for: journal).count, 2)
        defer {
            XCTAssertFalse(history.canUndo(journal), "an operation is undone once")
            XCTAssertNil(history.lastUndoableRename)
        }
        let undone = await history.undo(journal)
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
}
