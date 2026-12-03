import XCTest
import FileCore
import DuplicateEngine
import History
@testable import Renamer

@MainActor
final class DuplicatesModelTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var settings: AppSettings!
    private var files: FileListModel!
    private var history: HistoryModel!
    private var model: DuplicatesModel!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-dupes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: "renamer-tests-\(UUID().uuidString)"))
        settings = AppSettings(defaults: defaults)
        files = FileListModel()
        history = HistoryModel(store: HistoryStore(directory: folder.appendingPathComponent(".history")), files: files)
        model = DuplicatesModel(files: files, settings: settings, history: history, cacheURL: nil)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func waitUntilDone() async {
        let deadline = Date().addingTimeInterval(10)
        while model.isScanning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testScanningAFolderFindsItsDuplicates() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("c.txt", "other")
        model.folders = [folder]
        model.start()
        XCTAssertTrue(model.isScanning)
        await waitUntilDone()
        let result = try XCTUnwrap(model.result)
        XCTAssertEqual(result.groups.map(\.kind), [.identical])
        XCTAssertEqual(model.visibleGroups.count, 1)
    }

    func testTheRenamerListCanBeTheSource() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        files.add([folder], options: ScanOptions())
        let deadline = Date().addingTimeInterval(10)
        while files.isScanning && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        model.source = .renamerList
        XCTAssertTrue(model.canStart)
        model.start()
        await waitUntilDone()
        XCTAssertEqual(model.result?.groups.count, 1)
    }

    func testCancelReturnsToTheStartWithoutAResult() async throws {
        for index in 0..<200 { try write("f\(index).txt", "content \(index % 3)") }
        model.folders = [folder]
        model.start()
        model.cancel()
        XCTAssertFalse(model.isScanning)
        XCTAssertNil(model.result)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(model.result, "a cancelled scan never delivers a result later")
    }

    func testFiltersAndMinimumScore() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("holiday photo.jpg", "one")
        try write("holiday photo (1).jpg", "two")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        XCTAssertEqual(Set(model.visibleGroups.map(\.kind)), [.identical, .likelyRelated])
        model.filter = .identical
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.identical])
        model.filter = .related
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.likelyRelated])
        model.filter = .all
        model.minimumScore = 100
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.identical], "identical groups always show")
    }

    func testOptionsAreRememberedAndOutOfRangeValuesClamped() throws {
        settings.duplicateOptions.concurrency = 8
        settings.duplicateOptions.scoring.minimumScore = 70
        XCTAssertEqual(AppSettings(defaults: defaults).duplicateOptions.concurrency, 8)
        XCTAssertEqual(AppSettings(defaults: defaults).duplicateOptions.scoring.minimumScore, 70)
        settings.duplicateOptions.concurrency = 500
        settings.duplicateOptions.scoring.sameName = -4
        let reloaded = AppSettings(defaults: defaults).duplicateOptions
        XCTAssertEqual(reloaded.concurrency, 16)
        XCTAssertEqual(reloaded.scoring.sameName, 0)
        settings.resetToDefaults()
        XCTAssertEqual(settings.duplicateOptions, DuplicateScanOptions())
    }

    func testLoweringTheMinimumScoreAfterAScanShowsMore() async throws {
        try write("holiday photo summer.jpg", "one")
        try write("holiday photos summer.jpg", "a longer second file")
        model.minimumScore = 90
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        XCTAssertTrue(model.visibleGroups.isEmpty)
        model.minimumScore = 60
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.likelyRelated])
    }

    func testOnlyGroupsOfCopiesClaimASaving() throws {
        try write("a.txt", "same")
        let item = try FileItem.load(folder.appendingPathComponent("a.txt"))
        let copies = DuplicateGroup(kind: .identical, files: [item, item], score: 100, evidence: [])
        let related = DuplicateGroup(kind: .likelyRelated, files: [item, item], score: 80, evidence: [])
        XCTAssertEqual(copies.shownSaving, item.size)
        XCTAssertNil(related.shownSaving, "likely-related files are not copies")
    }

    func testAScanDropsCacheEntriesOfFilesThatAreGone() async throws {
        let cacheURL = folder.appendingPathComponent("cache/hash-cache.sqlite")
        model = DuplicatesModel(files: files, settings: settings, history: history, cacheURL: cacheURL)
        try write("a.txt", "same")
        try write("b.txt", "same")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        XCTAssertEqual(try HashCache(url: cacheURL).count, 2)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("b.txt"))
        model.clearResult()
        model.start()
        await waitUntilDone()
        let deadline = Date().addingTimeInterval(5)
        while try HashCache(url: cacheURL).count > 1 && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(try HashCache(url: cacheURL).count, 1)
    }
}
