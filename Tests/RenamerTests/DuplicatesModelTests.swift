import XCTest
import CoreGraphics
import ImageIO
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
        settings.protectedRules = [] // the temporary folder is under /private, protected by default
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

    /// In a group that isn't identical, new rules choose nothing new, but the file they now keep is
    /// never left chosen.
    func testChangingTheRulesUnchoosesTheNewKeeperInRelatedGroups() async throws {
        try write("holiday photo.jpg", "small")
        try write("holiday photo (1).jpg", "a good deal larger")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        let related = try XCTUnwrap(model.visibleGroups.first { $0.kind == .likelyRelated })
        model.rules = [.keepLargest]
        XCTAssertTrue(model.selected.isEmpty, "related groups are never chosen automatically")
        model.applyRules(to: related)
        XCTAssertEqual(model.selected.map(\.lastPathComponent), ["holiday photo.jpg"])
        model.rules = [.keepSmallest]
        XCTAssertFalse(model.isSelected(model.keeper(of: related)))
        XCTAssertTrue(model.selected.isEmpty)
    }

    /// A copy chosen in its identical group stays chosen, even when it is also what a related group
    /// now keeps.
    func testChangingTheRulesKeepsCopiesChosenInIdenticalGroups() async throws {
        try write("zz.bin", "the same longer content")
        try write("holiday photo (1).jpg", "the same longer content")
        try write("holiday photo.jpg", "short")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        // The identical group keeps zz.bin and chooses the copy; the related group (no zz.bin) keeps
        // the larger file, which is that same copy.
        model.rules = [.keepMatching("*/zz.bin"), .keepLargest]
        let groups = try XCTUnwrap(model.result?.groups)
        let identical = try XCTUnwrap(groups.first { $0.kind == .identical })
        let chosen = Selection.toRemove(in: identical, rules: model.rules)
        let overlapping = groups.filter { $0.kind != .identical }.map { model.keeper(of: $0) }.filter(chosen.contains)
        XCTAssertFalse(overlapping.isEmpty, "the test needs a copy that a related group keeps: "
                       + "\(groups.map { "\($0.kind) \($0.files.map(\.name)) keep \(model.keeper(of: $0).lastPathComponent)" })")
        XCTAssertTrue(chosen.allSatisfy(model.isSelected))
    }

    /// A rules change never leaves a whole related group chosen: when the file it keeps is a copy
    /// chosen elsewhere, the files chosen by hand in that group are taken off.
    func testChangingTheRulesNeverChoosesAWholeRelatedGroup() async throws {
        try write("zz.bin", "the same longer content")
        try write("holiday photo (1).jpg", "the same longer content")
        try write("holiday photo.jpg", "short")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        let related = try XCTUnwrap(model.result?.groups.first { $0.kind == .likelyRelated })
        model.toggle(folder.appendingPathComponent("holiday photo.jpg").standardizedFileURL)
        model.rules = [.keepMatching("*/zz.bin"), .keepLargest]
        XCTAssertFalse(related.files.allSatisfy { model.isSelected($0.url) }, "\(model.selected.map(\.lastPathComponent))")
        XCTAssertTrue(model.selected.contains { $0.lastPathComponent == "holiday photo (1).jpg" }, "the copy stays chosen")
    }

    /// A gradient with a disc, as a PNG of the given size: two sizes look alike.
    private func picture(_ name: String, width: Int, height: Int) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let colors = [CGColor(red: 0.1, green: 0.1, blue: 0.5, alpha: 1), CGColor(red: 0.95, green: 0.85, blue: 0.4, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: 0), options: [])
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 10, y: height / 2, width: width / 4, height: width / 4))
        let image = try XCTUnwrap(context.makeImage())
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testVisuallySimilarImagesHaveTheirOwnFilter() async throws {
        try picture("sunset.png", width: 400, height: 300)
        try picture("small.png", width: 120, height: 90)
        try write("holiday photo.txt", "one")
        try write("holiday photo (1).txt", "two")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        model.filter = .visual
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.visuallySimilar])
        model.filter = .related
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.likelyRelated])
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

    func testAReportHasTheGroupsShownAndWhatIsChosen() async throws {
        settings.protectedRules = []
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("holiday photo.txt", "one")
        try write("holiday photo (1).txt", "two")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        model.filter = .identical
        let url = folder.appendingPathComponent("report.csv")
        try await model.exportReport(.csv, to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\"a.txt\""))
        XCTAssertFalse(text.contains("holiday"), "only the groups shown")
        XCTAssertEqual(text.components(separatedBy: ",yes").count - 1, 2, "one file kept, one chosen")
        let json = folder.appendingPathComponent("report.json")
        try await model.exportReport(.json, to: json)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(contentsOf: json)))
    }
}

// MARK: - File kinds

extension DuplicatesModelTests {
    /// Only what is on screen is removed: files chosen in groups a filter hides stay, and are counted apart.
    func testRemovingLeavesFilesInHiddenGroups() async throws {
        try write("a.txt", "same text")
        try write("b.txt", "same text")
        try write("a.jpg", "same picture")
        try write("b.jpg", "same picture")
        settings.duplicateOptions.findSimilarNames = false // only the two identical groups
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        XCTAssertEqual(model.selected.count, 2, "one copy chosen in each identical group")
        model.kindFilter = [.image]
        let plan = model.removalPlan() // blocked: temporary folders are protected by default
        XCTAssertEqual((plan.items + plan.blocked.map(\.item)).map { ($0.name as NSString).pathExtension }, ["jpg"])
        XCTAssertEqual(model.shownSelection.count, 1)
        XCTAssertEqual(model.hiddenSelectionCount, 1)
        XCTAssertEqual(model.selectedSize, Int64("same picture".utf8.count))
        model.kindFilter = []
        let all = model.removalPlan()
        XCTAssertEqual(all.items.count + all.blocked.count, 2)
        XCTAssertEqual(model.hiddenSelectionCount, 0)
    }

    /// The results can be narrowed to kinds of file without a new search; none chosen shows all.
    func testResultsCanBeFilteredByKind() async throws {
        try write("a.txt", "same")
        try write("b.txt", "same")
        try write("holiday photo.jpg", "one")
        try write("holiday photo (1).jpg", "two")
        model.folders = [folder]
        model.start()
        await waitUntilDone()
        model.kindFilter = [.image]
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.likelyRelated])
        model.kindFilter = [.document]
        XCTAssertEqual(model.visibleGroups.map(\.kind), [.identical])
        model.kindFilter = [.video]
        XCTAssertTrue(model.visibleGroups.isEmpty)
        model.kindFilter = []
        XCTAssertEqual(Set(model.visibleGroups.map(\.kind)), [.identical, .likelyRelated])
    }
}
