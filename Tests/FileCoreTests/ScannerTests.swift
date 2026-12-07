import XCTest
@testable import FileCore

final class ScannerTests: XCTestCase {
    private var temp: TempDir!

    override func setUp() { temp = TempDir() }
    override func tearDown() { temp.remove() }

    private struct Collected {
        var items: [FileItem] = []
        var issues: [ScanIssue] = []
        var finished: [ScanProgress] = []
        var eventsAfterFinish = 0
        var names: [String] { items.map(\.name).sorted() }
    }

    private func scan(_ roots: [URL], _ options: ScanOptions = ScanOptions()) async -> Collected {
        var result = Collected()
        for await event in Scanner(options: options).scan(roots) {
            if !result.finished.isEmpty { result.eventsAfterFinish += 1 }
            switch event {
            case .items(let batch): result.items += batch
            case .issue(let issue): result.issues.append(issue)
            case .progress: break
            case .finished(let progress): result.finished.append(progress)
            }
        }
        return result
    }

    private func assertNames(_ roots: [URL], _ options: ScanOptions = ScanOptions(), _ expected: [String],
                             file: StaticString = #filePath, line: UInt = #line) async {
        let names = await scan(roots, options).names
        XCTAssertEqual(names, expected, file: file, line: line)
    }

    private func makeTree() {
        temp.file("a/1.jpg", bytes: 10)
        temp.file("a/b/2.JPG", bytes: 0)
        temp.file("a/b/c/3.txt", bytes: 10)
        temp.file("a/.h.jpg", bytes: 10)
    }

    /// The scanner uses what the folder listing already fetched; the items must be exactly what
    /// loading each one on its own gives (names stored decomposed, links, packages, nested folders).
    func testScannedItemsMatchLoadingEachOne() async throws {
        _ = temp.file("a.txt", bytes: 3)
        _ = temp.file("Sub folder/b.jpg", bytes: 10)
        _ = temp.dir("Album.photoslibrary")
        let nfd = temp.url.appendingPathComponent("Sub folder").path + "/" + "Sjöbod.txt".decomposedStringWithCanonicalMapping
        FileManager.default.createFile(atPath: nfd, contents: Data("x".utf8))
        try FileManager.default.createSymbolicLink(at: temp.url.appendingPathComponent("link"),
                                                   withDestinationURL: temp.url.appendingPathComponent("a.txt"))
        let scanned = await scan([temp.url]).items
        XCTAssertTrue(Set(["a.txt", "b.jpg", "link"]).isSubset(of: scanned.map(\.name)))
        XCTAssertTrue(scanned.contains { $0.name.precomposedStringWithCanonicalMapping == "Sjöbod.txt" })
        for item in scanned {
            XCTAssertEqual(item, try FileItem.load(item.url), item.name)
        }
    }

    func testRecursiveScanSkipsHiddenByDefault() async {
        makeTree()
        let result = await scan([temp.url.appendingPathComponent("a")])
        XCTAssertEqual(result.names, ["1.jpg", "2.JPG", "3.txt"])
        XCTAssertEqual(result.finished.count, 1)
        XCTAssertEqual(result.finished.first?.filesFound, 3)
        XCTAssertEqual(result.eventsAfterFinish, 0)
    }

    func testIncludeHidden() async {
        makeTree()
        var options = ScanOptions()
        options.includeHidden = true
        let result = await scan([temp.url.appendingPathComponent("a")], options)
        XCTAssertEqual(result.names, [".h.jpg", "1.jpg", "2.JPG", "3.txt"])
    }

    func testMaxDepthAndNonRecursive() async {
        makeTree()
        var options = ScanOptions()
        options.maxDepth = 1
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg"])
        options = ScanOptions()
        options.recursive = false
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg"])
        options.maxDepth = 2
        options.recursive = true
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg", "2.JPG"])
    }

    func testExtensionFiltersIgnoreCase() async {
        makeTree()
        var options = ScanOptions()
        options.includeExtensions = ["jpg"]
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg", "2.JPG"])
        options = ScanOptions()
        options.excludeExtensions = ["JPG"]
        await assertNames([temp.url.appendingPathComponent("a")], options, ["3.txt"])
    }

    func testExcludedFolders() async {
        makeTree()
        var options = ScanOptions()
        options.excludedFolders = [temp.url.appendingPathComponent("a/b")]
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg"])
    }

    func testSizeLimits() async {
        makeTree()
        var options = ScanOptions()
        options.minSize = 5
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg", "3.txt"])
        options = ScanOptions()
        options.maxSize = 5
        await assertNames([temp.url.appendingPathComponent("a")], options, ["2.JPG"])
    }

    func testIncludeFoldersEmitsDirectories() async {
        makeTree()
        var options = ScanOptions()
        options.includeFolders = true
        await assertNames([temp.url.appendingPathComponent("a")], options, ["1.jpg", "2.JPG", "3.txt", "b", "c"])
    }

    func testPackageIsOneItemUnlessDescending() async {
        temp.file("p/Tool.app/Contents/Info.plist", bytes: 4)
        temp.file("p/x.txt")
        let root = temp.url.appendingPathComponent("p")
        let result = await scan([root])
        XCTAssertEqual(result.names, ["Tool.app", "x.txt"])
        XCTAssertEqual(result.items.first { $0.name == "Tool.app" }?.isPackage, true)

        var options = ScanOptions()
        options.descendIntoPackages = true
        await assertNames([root], options, ["Info.plist", "x.txt"])
    }

    func testFileRootIsEmittedDirectly() async {
        let file = temp.file("single.txt", bytes: 2)
        let result = await scan([file])
        XCTAssertEqual(result.names, ["single.txt"])
    }

    func testSymlinksAreItemsNotFollowedByDefault() async throws {
        temp.file("s/real/inside.txt")
        let link = temp.url.appendingPathComponent("s/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: temp.url.appendingPathComponent("s/real"))
        let result = await scan([temp.url.appendingPathComponent("s")])
        XCTAssertEqual(result.names, ["inside.txt", "link"])
        XCTAssertEqual(result.items.first { $0.name == "link" }?.isSymlink, true)
    }

    func testSymlinkLoopTerminatesWhenFollowing() async throws {
        temp.file("loop/a/file.txt")
        let loop = temp.url.appendingPathComponent("loop/a/back")
        try FileManager.default.createSymbolicLink(at: loop, withDestinationURL: temp.url.appendingPathComponent("loop"))
        var options = ScanOptions()
        options.followSymlinks = true
        let started = Date()
        let result = await scan([temp.url.appendingPathComponent("loop")], options)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(result.names, ["file.txt"])
    }

    func testUnreadableFolderIsReportedAndScanContinues() async throws {
        temp.file("r/ok.txt")
        temp.file("r/locked/secret.txt")
        let locked = temp.url.appendingPathComponent("r/locked")
        chmod(locked.path, 0)
        defer { chmod(locked.path, 0o755) }
        let result = await scan([temp.url.appendingPathComponent("r")])
        XCTAssertEqual(result.names, ["ok.txt"])
        XCTAssertEqual(result.issues.count, 1)
        XCTAssertEqual(result.issues.first?.url.lastPathComponent, "locked")
        XCTAssertEqual(result.finished.first?.issues, 1)
    }

    func testDepthLimitDoesNotReadFoldersBeyondIt() async {
        temp.file("d/top.txt")
        temp.file("d/locked/inner.txt")
        let locked = temp.url.appendingPathComponent("d/locked")
        chmod(locked.path, 0)
        defer { chmod(locked.path, 0o755) }
        var options = ScanOptions()
        options.recursive = false
        let result = await scan([temp.url.appendingPathComponent("d")], options)
        XCTAssertEqual(result.names, ["top.txt"])
        XCTAssertTrue(result.issues.isEmpty, "a folder below the limit must not be read: \(result.issues)")
        options.includeFolders = true
        await assertNames([temp.url.appendingPathComponent("d")], options, ["locked", "top.txt"])
    }

    func testHardLinksAreListedUnderEveryName() async throws {
        let original = temp.file("h/photo.jpg", bytes: 4)
        try FileManager.default.linkItem(at: original, to: temp.url.appendingPathComponent("h/copy.jpg"))
        let result = await scan([temp.url.appendingPathComponent("h")])
        XCTAssertEqual(result.names, ["copy.jpg", "photo.jpg"])
    }

    func testMissingRootIsAnIssue() async {
        let result = await scan([temp.url.appendingPathComponent("gone")])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.issues.count, 1)
        XCTAssertEqual(result.finished.count, 1)
    }

    func testDecomposedNamesKeepTheirSpelling() async {
        let nfd = "Ma\u{0308}rta.txt" // "Märta" decomposed
        temp.file("u/\(nfd)")
        let result = await scan([temp.url.appendingPathComponent("u")])
        let onDisk = temp.names(in: "u")
        XCTAssertEqual(result.items.map { Array($0.name.unicodeScalars) }, onDisk.map { Array($0.unicodeScalars) })
    }

    func testCancellingTheConsumerStopsTheScan() async {
        let big = temp.dir("big")
        for index in 0..<20_000 {
            FileManager.default.createFile(atPath: big.appendingPathComponent("f\(index)").path, contents: nil)
        }
        let started = Date()
        let task = Task {
            var batches = 0
            for await event in Scanner(options: ScanOptions()).scan([big]) {
                if case .items = event { batches += 1; if batches == 1 { break } }
            }
            return batches
        }
        let batches = await task.value
        XCTAssertEqual(batches, 1)
        // A guard against hanging until the whole folder is read; shared CI runners need ~4 s here.
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testOptionsRoundTripThroughJSON() throws {
        var options = ScanOptions()
        options.includeExtensions = ["jpg"]
        options.maxDepth = 3
        let decoded = try JSONDecoder().decode(ScanOptions.self, from: JSONEncoder().encode(options))
        XCTAssertEqual(decoded, options)
    }
}
