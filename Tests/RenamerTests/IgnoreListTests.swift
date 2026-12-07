import XCTest
import FileCore
import DuplicateEngine
import History
@testable import Renamer

/// "Not duplicates": dismissed matches stay hidden, in this result and in later searches.
@MainActor
final class IgnoreListTests: XCTestCase {
    private var base: URL!
    private var folder: URL!
    private var listFile: AppDataFile!
    private var settings: AppSettings!
    private var files: FileListModel!
    private var history: HistoryModel!
    private var model: DuplicatesModel!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-ignore-\(UUID().uuidString)")
        folder = base.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        listFile = AppDataFile(url: base.appendingPathComponent("support/ignored-matches.json"),
                               maximumSize: IgnoredMatches.maximumFileSize)
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: "renamer-tests-\(UUID().uuidString)")))
        settings.protectedRules = [] // the temporary folder is under /private, protected by default
        settings.duplicateOptions.findSimilarNames = false
        files = FileListModel()
        history = HistoryModel(store: HistoryStore(directory: base.appendingPathComponent("history")), files: files)
        model = makeModel()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: base) }

    private func makeModel() -> DuplicatesModel {
        DuplicatesModel(files: files, settings: settings, history: history, cacheURL: nil, ignoredFile: listFile)
    }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func scan(_ model: DuplicatesModel) async {
        model.folders = [folder]
        model.start()
        let deadline = Date().addingTimeInterval(10)
        while model.isScanning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testDismissedGroupDisappearsAndStaysHidden() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("c.txt", "other")
        try write("d.txt", "other")
        await scan(model)
        XCTAssertEqual(model.visibleGroups.count, 2)
        let group = try XCTUnwrap(model.visibleGroups.first { $0.files.contains { $0.name == "a.txt" } })
        model.dismiss(group)
        await model.settleShown()
        XCTAssertEqual(model.visibleGroups.count, 1)
        XCTAssertEqual(model.hiddenByIgnore, 1)
        XCTAssertTrue(model.selected.allSatisfy { !group.files.map(\.url).contains($0) }, "its files left the selection")
        await model.settleSaves()

        // A new model (the next launch) reads the list and hides the group in a new search.
        let again = makeModel()
        await again.settleLoad()
        await scan(again)
        XCTAssertEqual(again.visibleGroups.count, 1)
        XCTAssertEqual(again.ignored.entries.count, 1)
    }

    func testDismissingOneFileKeepsTheOthersTogether() async throws {
        for name in ["a.txt", "b.txt", "c.txt"] { try write(name, "same") }
        await scan(model)
        let group = try XCTUnwrap(model.visibleGroups.first)
        let fileC = try XCTUnwrap(group.files.first { $0.name == "c.txt" })
        model.dismiss(fileC.url, in: group)
        await model.settleShown()
        XCTAssertEqual(model.visibleGroups.first?.files.map(\.name), ["a.txt", "b.txt"])
        XCTAssertFalse(model.isSelected(fileC.url))
    }

    func testForgettingBringsTheMatchBack() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        await scan(model)
        model.dismiss(try XCTUnwrap(model.visibleGroups.first))
        await model.settleShown()
        XCTAssertTrue(model.visibleGroups.isEmpty)
        model.forgetIgnored(Set(model.ignored.entries))
        await model.settleShown()
        XCTAssertEqual(model.visibleGroups.count, 1)
    }

    func testDamagedIgnoreFileIsIgnored() async throws {
        try FileManager.default.createDirectory(at: listFile.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ damaged".utf8).write(to: listFile.url)
        let damaged = makeModel()
        await damaged.settleLoad()
        XCTAssertTrue(damaged.ignored.isEmpty)
        XCTAssertNotNil(damaged.ignoredWarning)
    }

    func testADecisionMadeWhileLoadingIsTheNewest() async throws {
        var saved = IgnoredMatches()
        try write("x.txt", "same")
        try write("y.txt", "same")
        await scan(model)
        let group = try XCTUnwrap(model.visibleGroups.first)
        saved.add(IgnoredMatch(group: group))
        try listFile.save(saved.encoded())

        let loading = makeModel()
        let fresh = IgnoredMatch(file: group.files[0].url, in: group)
        loading.dismiss(group.files[0].url, in: group)
        await loading.settleLoad()
        XCTAssertEqual(loading.ignored.entries, [saved.entries[0], fresh])
    }
}
