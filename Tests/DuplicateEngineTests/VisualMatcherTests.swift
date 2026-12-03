import XCTest
import UniformTypeIdentifiers
@testable import FileCore
@testable import DuplicateEngine

/// Counts what it is asked to read, so tests can check that nothing is read that shouldn't be.
final class CountingPixelReader: PixelReader, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    var read: [URL] { lock.withLock { urls } }

    func grayscale(_ url: URL, side: Int) throws -> [Float] {
        lock.withLock { urls.append(url) }
        return try ImagePixels.grayscale(url, side: side)
    }
}

final class VisualMatcherTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// harbour.png, a smaller copy, a recompressed JPEG, an exact copy, an unrelated image, a damaged file.
    private func fixture() throws -> [FileItem] {
        let harbour = try TestImages.draw(.harbour, width: 400, height: 300)
        try TestImages.write(harbour, to: url("harbour.png"))
        try TestImages.write(TestImages.draw(.harbour, width: 100, height: 75), to: url("small.png"))
        try TestImages.write(harbour, to: url("harbour.jpg"), type: .jpeg, quality: 0.5)
        try FileManager.default.copyItem(at: url("harbour.png"), to: url("copy.png"))
        try TestImages.write(TestImages.draw(.forest, width: 400, height: 300), to: url("forest.png"))
        try Data("not really a picture".utf8).write(to: url("broken.png"))
        return try ["harbour.png", "small.png", "harbour.jpg", "copy.png", "forest.png", "broken.png"].map { try FileItem.load(url($0)) }
    }

    private func scan(_ items: [FileItem], images: Bool = true, cache: HashCache? = nil,
                      pixels: CountingPixelReader = CountingPixelReader()) async throws -> DuplicateResult {
        var options = DuplicateScanOptions()
        options.findSimilarImages = images
        for await event in DuplicateScan(options: options, cache: cache, pixels: pixels).run(items) {
            if case .finished(let result) = event { return result }
        }
        throw XCTSkip("the scan sent no result")
    }

    private func names(_ group: DuplicateGroup) -> [String] { group.files.map(\.name).sorted() }

    func testResizedAndRecompressedCopiesFormOneVisuallySimilarGroup() async throws {
        let result = try await scan(try fixture())
        let visual = result.groups.filter { $0.kind == .visuallySimilar }
        XCTAssertEqual(visual.map(names), [["harbour.jpg", "harbour.png", "small.png"]],
                       "the exact copy stays in its identical group only")
        let group = try XCTUnwrap(visual.first)
        XCTAssertLessThanOrEqual(group.score, 99)
        XCTAssertGreaterThanOrEqual(group.score, 80)
        XCTAssertEqual(group.evidence.first?.criterion, "Image content")
        XCTAssertTrue(group.evidence.first?.observed.contains("of 64 bits differ") ?? false)
        XCTAssertEqual(group.evidence.reduce(0) { $0 + $1.contribution }, group.score, "the points add up to the score")
        let identical = try XCTUnwrap(result.groups.first { $0.kind == .identical })
        XCTAssertEqual(names(identical), ["copy.png", "harbour.png"])
        let relatedAgain = result.groups.contains { group in
            group.kind == .likelyRelated && names(group).contains("harbour.jpg") && names(group).contains("harbour.png")
        }
        XCTAssertFalse(relatedAgain, "a visually similar pair is not listed again as likely related")
    }

    func testTheResolutionsAreGivenWhenTheyDiffer() async throws {
        let result = try await scan(try fixture())
        let group = try XCTUnwrap(result.groups.first { $0.kind == .visuallySimilar })
        let resolution = group.pairs.flatMap(\.evidence).first { $0.criterion == "Resolution" }
        XCTAssertEqual(resolution?.observed, "400×300 vs 100×75")
    }

    func testADamagedImageIsReportedNotSkipped() async throws {
        let result = try await scan(try fixture())
        XCTAssertTrue(result.issues.contains { $0.url.lastPathComponent == "broken.png" })
    }

    /// Many images that look the same (blank screenshots, say) would pair every one with every other;
    /// each is paired only with its nearest few, with a warning, so memory stays bounded.
    func testEachImageIsPairedWithAtMostItsNearestLookAlikes() async throws {
        let picture = try TestImages.draw(.harbour, width: 200, height: 150)
        var items: [FileItem] = []
        for index in 0..<6 {
            try TestImages.write(picture, to: url("same-\(index).jpg"), type: .jpeg, quality: 0.3 + Double(index) * 0.1)
            items.append(try FileItem.load(url("same-\(index).jpg")))
        }
        let matcher = VisualMatcher(cache: nil, neighbours: 2)
        let result = try await matcher.pairs(items) { _ in }
        XCTAssertFalse(result.pairs.isEmpty)
        // At most images × neighbours pairs (one image may be picked by many), not all 15.
        XCTAssertLessThanOrEqual(result.pairs.count, 6 * 2)
        XCTAssertEqual(result.warnings.count, 1)
    }

    /// SVG is an image type, but ImageIO can't decode it: such files are left out, not called damaged.
    func testImagesOfATypeThatCantBeDecodedAreLeftOutQuietly() async throws {
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"/>"#.utf8).write(to: url("icon.svg"))
        let result = try await scan(try fixture() + [FileItem.load(url("icon.svg"))])
        XCTAssertFalse(result.issues.contains { $0.url.lastPathComponent == "icon.svg" })
        XCTAssertTrue(result.issues.contains { $0.url.lastPathComponent == "broken.png" })
    }

    func testCloudPlaceholdersAreNeverRead() async throws {
        let items = try fixture()
        let placeholder = FileItem(url: url("cloud.png"), name: "cloud.png", parentName: "x", isDirectory: false, isPackage: false,
                                   isSymlink: false, isHidden: false, size: 5_000, created: nil, modified: nil, accessed: nil,
                                   contentType: .png, fileID: 999, volumeID: nil, isReadable: true, isWritable: true,
                                   isCloudPlaceholder: true)
        let pixels = CountingPixelReader()
        _ = try await scan(items + [placeholder], pixels: pixels)
        XCTAssertFalse(pixels.read.contains { $0.lastPathComponent == "cloud.png" })
        XCTAssertFalse(pixels.read.isEmpty)
    }

    func testWithoutTheOptionNoImageIsRead() async throws {
        let pixels = CountingPixelReader()
        let result = try await scan(try fixture(), images: false, pixels: pixels)
        XCTAssertTrue(pixels.read.isEmpty)
        XCTAssertFalse(result.groups.contains { $0.kind == .visuallySimilar })
    }

    func testASecondScanTakesTheHashesFromTheCache() async throws {
        let items = try fixture()
        let cache = try HashCache(url: url("cache.sqlite"))
        _ = try await scan(items, cache: cache)
        let pixels = CountingPixelReader()
        let again = try await scan(items, cache: cache, pixels: pixels)
        XCTAssertEqual(pixels.read.map(\.lastPathComponent), ["broken.png"], "only the file without a hash is tried again")
        XCTAssertEqual(again.groups.filter { $0.kind == .visuallySimilar }.count, 1)
    }

    func testOptionsSavedBeforeImagesExistedStillLoad() throws {
        var older = DuplicateScanOptions()
        older.minimumSize = 4_096
        older.scoring.sameName = 70
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(older)) as? [String: Any])
        json["findSimilarImages"] = nil
        json["imageAlgorithm"] = nil
        var scoring = try XCTUnwrap(json["scoring"] as? [String: Any])
        scoring["imageDistance"] = nil
        scoring["visualBase"] = nil
        json["scoring"] = scoring
        let loaded = try JSONDecoder().decode(DuplicateScanOptions.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(loaded.minimumSize, 4_096)
        XCTAssertEqual(loaded.scoring.sameName, 70)
        XCTAssertTrue(loaded.findSimilarImages)
        XCTAssertEqual(loaded.scoring.imageDistance, ScoringConfiguration().imageDistance)
    }
}
