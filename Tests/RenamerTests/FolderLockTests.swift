import XCTest
import FileCore
import DuplicateEngine
import History
@testable import Renamer

/// Locked folders, protected files and "only matches between folders" in the duplicate results.
@MainActor
final class FolderLockTests: XCTestCase {
    private var base: URL!
    private var folderA: URL!
    private var folderB: URL!
    private var settings: AppSettings!
    private var files: FileListModel!
    private var history: HistoryModel!
    private var model: DuplicatesModel!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-locks-\(UUID().uuidString)")
        folderA = base.appendingPathComponent("A")
        folderB = base.appendingPathComponent("B")
        for folder in [folderA!, folderB!] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: "renamer-tests-\(UUID().uuidString)")))
        settings.protectedRules = [] // the temporary folder is under /private, protected by default
        settings.duplicateOptions.findSimilarNames = false
        files = FileListModel()
        history = HistoryModel(store: HistoryStore(directory: base.appendingPathComponent("history")), files: files)
        model = DuplicatesModel(files: files, settings: settings, history: history, cacheURL: nil)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: base) }

    private func write(_ folder: URL, _ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func scan() async {
        model.folders = [folderA, folderB]
        model.start()
        let deadline = Date().addingTimeInterval(10)
        while model.isScanning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func inA(_ url: URL) -> Bool { url.path.hasPrefix(folderA.resolvingSymlinksInPath().path) || url.path.hasPrefix(folderA.path) }

    func testLockingFolderDeselectsItsFiles() async throws {
        try write(folderA, "a.txt", "same")
        try write(folderB, "b.txt", "same")
        await scan()
        XCTAssertEqual(model.selected.count, 1)
        model.setLocked(folderA, true)
        model.setLocked(folderB, false)
        model.applyRules(to: nil)
        XCTAssertEqual(model.selected.count, 1)
        XCTAssertFalse(model.selected.contains(where: inA), "a file in a locked folder is chosen")
        model.setLocked(folderB, true)
        XCTAssertTrue(model.selected.isEmpty, "locking a folder takes its files out of the selection")
    }

    func testToggleRefusesLockedFile() async throws {
        try write(folderA, "a.txt", "same")
        try write(folderB, "b.txt", "same")
        await scan()
        model.setLocked(folderA, true)
        let fileInA = try XCTUnwrap(model.result?.groups.first?.files.first(where: { inA($0.url) }))
        model.toggle(fileInA.url)
        XCTAssertFalse(model.isSelected(fileInA.url))
        XCTAssertTrue(model.isLocked(fileInA.url))
        XCTAssertNotNil(model.lockReason(fileInA.url))
    }

    func testRulesNeverChooseProtectedFile() async throws {
        try write(folderA, "a.txt", "same")
        try write(folderB, "b.txt", "same")
        settings.protectedRules = [PathRule(path: folderB.path, kind: .deny)]
        await scan()
        XCTAssertEqual(model.selected.count, 1)
        XCTAssertTrue(model.selected.allSatisfy(inA), "the protected file in B was chosen")
        let group = try XCTUnwrap(model.result?.groups.first)
        model.invert(group)
        XCTAssertTrue(model.selected.isEmpty || model.selected.allSatisfy(inA))
    }

    func testBetweenFoldersNeedsNoNewSearch() async throws {
        try write(folderA, "a1.txt", "x")
        try write(folderA, "a2.txt", "x")
        try write(folderA, "a3.txt", "y")
        try write(folderB, "b1.txt", "y")
        await scan()
        XCTAssertEqual(model.visibleGroups.count, 2)
        model.betweenFolders = true
        await model.settleShown()
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.visibleGroups.count, 1)
        XCTAssertEqual(model.visibleGroups.first?.files.map(\.name).sorted(), ["a3.txt", "b1.txt"])
        XCTAssertEqual(model.shownSelection.count, 1, "only the shown group's chosen file counts")
        model.betweenFolders = false
        await model.settleShown()
        XCTAssertEqual(model.visibleGroups.count, 2)
    }

    func testAFilterChangedDuringARemovalNeverBringsRemovedFilesBack() async throws {
        for index in 0..<20 { try write(folderA, "copy \(index).txt", "same") }
        try write(folderB, "other.txt", "same")
        await scan()
        let plan = model.removalPlan()
        let removal = Task { await model.remove(plan, permanently: true) }
        let deadline = Date().addingTimeInterval(5)
        while !model.isRemoving && Date() < deadline { await Task.yield() }
        model.betweenFolders = true
        _ = await removal.value
        await model.settleShown()
        let removed = Set(plan.items.map(\.url))
        XCTAssertFalse(model.shownGroups.contains { $0.files.contains { removed.contains($0.url) } })
    }

    func testAFilterTurnedOnDuringARemovalApplies() async throws {
        for index in 0..<3 { try write(folderA, "x\(index).txt", "x") }
        try write(folderA, "y.txt", "y")
        try write(folderB, "y.txt", "y")
        await scan()
        model.clearSelection()
        let inside = try XCTUnwrap(model.visibleGroups.first { $0.files.count == 3 })
        model.toggle(inside.files[0].url)
        let plan = model.removalPlan()
        let removal = Task { await model.remove(plan, permanently: true) }
        let deadline = Date().addingTimeInterval(5)
        while !model.isRemoving && Date() < deadline { await Task.yield() }
        model.betweenFolders = true
        _ = await removal.value
        await model.settleShown()
        XCTAssertEqual(model.visibleGroups.count, 1, "the copies inside folder A are hidden")
        XCTAssertEqual(Set(model.visibleGroups.first?.files.map(\.name) ?? []), ["y.txt"])
    }
}
