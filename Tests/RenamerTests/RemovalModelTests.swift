import XCTest
import FileCore
import DuplicateEngine
import History
@testable import Renamer

/// Choosing duplicates to remove, moving them to the Trash, and restoring them from History.
@MainActor
final class RemovalModelTests: XCTestCase {
    private var base: URL!
    private var folder: URL!
    private var defaults: UserDefaults!
    private var settings: AppSettings!
    private var files: FileListModel!
    private var history: HistoryModel!
    private var model: DuplicatesModel!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-removal-\(UUID().uuidString)")
        folder = base.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: "renamer-tests-\(UUID().uuidString)"))
        settings = AppSettings(defaults: defaults)
        settings.protectedRules = [] // the temporary folder is under /private, protected by default
        files = FileListModel()
        history = HistoryModel(store: HistoryStore(directory: base.appendingPathComponent("history")), files: files)
        model = DuplicatesModel(files: files, settings: settings, history: history, cacheURL: nil)
    }

    override func tearDown() async throws {
        for journal in history.store.all() {
            for entry in journal.removals ?? [] where !entry.restored {
                if let trashed = entry.trashed { try? FileManager.default.removeItem(atPath: trashed) }
            }
        }
        try? FileManager.default.removeItem(at: base)
    }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func listing() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func scan() async {
        model.folders = [folder]
        model.start()
        let deadline = Date().addingTimeInterval(10)
        while model.isScanning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func group(_ kind: MatchKind) throws -> DuplicateGroup {
        try XCTUnwrap(model.result?.groups.first { $0.kind == kind })
    }

    private func names(_ urls: Set<URL>) -> [String] { urls.map(\.lastPathComponent).sorted() }

    func testIdenticalGroupsGetEveryFileButTheKeeperSelected() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("c.txt", "same")
        try write("holiday photo summer.jpg", "one")
        try write("holiday photos summer.jpg", "a longer second file")
        await scan()
        let identical = try group(.identical)
        XCTAssertEqual(model.selected.count, 2)
        XCTAssertFalse(model.selected.contains(model.keeper(of: identical)))
        let related = try group(.likelyRelated)
        XCTAssertTrue(related.files.allSatisfy { !model.selected.contains($0.url) }, "never pre-selected")
        XCTAssertEqual(model.selectedSize, 8)
    }

    func testARuleAppliedToARelatedGroupIsListedAsChosenByYou() async throws {
        try write("holiday photo summer.jpg", "one")
        try write("holiday photos summer.jpg", "a longer second file")
        await scan()
        model.applyRules(to: try group(.likelyRelated))
        let plan = model.removalPlan()
        XCTAssertEqual(plan.items.count, 1)
        XCTAssertEqual(plan.chosenNotIdentical.count, 1)
    }

    func testSelectingAWholeGroupByHandIsFlagged() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan()
        let identical = try group(.identical)
        model.toggle(model.keeper(of: identical))
        XCTAssertEqual(model.removalPlan().wholeGroups.map(\.id), [identical.id])
    }

    func testInvertNeverSelectsTheWholeGroup() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan()
        let identical = try group(.identical)
        model.clearSelection()
        model.invert(identical)
        XCTAssertEqual(model.selected.count, 1)
    }

    func testProtectedFilesAreBlocked() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan()
        settings.protectedRules = [PathRule(path: folder.path, kind: .deny)]
        let plan = model.removalPlan()
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.blocked.count, 1)
    }

    func testTrashingRemovesTheFilesFromDiskAndTheResult() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("c.txt", "other")
        await scan()
        let keeper = model.keeper(of: try group(.identical)).lastPathComponent
        let outcome = await model.remove(model.removalPlan(), permanently: false)
        XCTAssertEqual(outcome.done, 1)
        XCTAssertEqual(listing(), [keeper, "c.txt"].sorted())
        XCTAssertEqual(model.result?.groups.count, 0, "a group of one is no group")
        XCTAssertTrue(model.selected.isEmpty)
        XCTAssertEqual(history.journals.first?.kind, .trash)
    }

    func testRestoreFromHistoryBringsThemBack() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan()
        _ = await model.remove(model.removalPlan(), permanently: false)
        let journal = try XCTUnwrap(history.journals.first)
        XCTAssertTrue(history.canRestore(journal))
        let request = await history.restorePlan(for: journal)
        XCTAssertEqual(request.items.map(\.problem), [nil])
        let outcome = await history.restore(request, protected: settings.protectedPaths)
        XCTAssertEqual(outcome.done, 1)
        XCTAssertEqual(listing(), ["a.txt", "b.txt"])
        XCTAssertFalse(history.canRestore(try XCTUnwrap(history.journals.first { $0.id == journal.id })))
    }

    func testPermanentDeleteCantBeRestored() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan()
        _ = await model.remove(model.removalPlan(), permanently: true)
        XCTAssertEqual(listing().count, 1)
        let journal = try XCTUnwrap(history.journals.first)
        XCTAssertEqual(journal.kind, .permanentDelete)
        XCTAssertFalse(history.canRestore(journal))
    }

    func testRulesAreRemembered() {
        settings.selectionRules = [.keepInFolders(["/A"]), .keepNewest]
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.selectionRules, [.keepInFolders(["/A"]), .keepNewest])
    }

    /// Review finding: the file marked "keep" must never stay chosen for removal.
    func testChangingTheRulesChoosesAgainInIdenticalGroups() async throws {
        for (index, name) in ["a.txt", "b.txt", "c.txt"].enumerated() {
            try write(name, "same")
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 100)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.appendingPathComponent(name).path)
        }
        await scan()
        XCTAssertEqual(names(model.selected), ["b.txt", "c.txt"], "keep the oldest")
        model.rules = [.keepNewest]
        XCTAssertEqual(names(model.selected), ["a.txt", "b.txt"])
        XCTAssertFalse(model.selected.contains(model.keeper(of: try group(.identical))))
    }

    /// Review finding: a scan started during a removal would list files that are on their way out.
    func testNoScanStartsWhileARemovalRuns() async throws {
        for index in 0..<60 { try write("copy \(index).txt", "same") }
        await scan()
        let plan = model.removalPlan()
        XCTAssertEqual(plan.items.count, 59)
        let removal = Task { await model.remove(plan, permanently: false) }
        let deadline = Date().addingTimeInterval(5)
        while !model.isRemoving && Date() < deadline { await Task.yield() }
        XCTAssertTrue(model.isRemoving)
        XCTAssertFalse(model.canStart)
        _ = await removal.value
        XCTAssertTrue(model.canStart)
    }

    func testFilesOnDrivesWithoutATrashAreListed() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan()
        let plan = model.removalPlan()
        XCTAssertEqual(plan.items.count, 1)
        let onStartupDisk = await model.filesWithoutTrash(plan.items)
        XCTAssertTrue(onStartupDisk.isEmpty)
        model.trashCheck = { _ in false }
        let withoutTrash = await model.filesWithoutTrash(plan.items)
        XCTAssertEqual(withoutTrash.map(\.url), plan.items.map(\.url))
    }
}
