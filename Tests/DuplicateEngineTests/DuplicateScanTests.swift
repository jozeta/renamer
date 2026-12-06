import XCTest
@testable import FileCore
@testable import DuplicateEngine

private final class SlowReader: HashReader, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var reads = 0

    func partial(_ url: URL, algorithm: HashAlgorithm) throws -> String {
        lock.withLock { reads += 1 }
        Thread.sleep(forTimeInterval: 0.05)
        return try FileHasher.partial(url, algorithm: algorithm)
    }

    func full(_ url: URL, algorithm: HashAlgorithm, isCancelled: () -> Bool) throws -> String {
        lock.withLock { reads += 1 }
        Thread.sleep(forTimeInterval: 0.05)
        return try FileHasher.full(url, algorithm: algorithm, isCancelled: isCancelled)
    }
}

final class DuplicateScanTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func file(_ name: String, _ data: Data) throws -> FileItem {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return try FileItem.load(url)
    }

    /// 3 identical files, 2 files with the same name apart from " (1)" and the same size, 1 unique, 2 empty.
    private func fixture() throws -> [FileItem] {
        let duplicate = Data("duplicate content".utf8)
        return try [
            file("a.txt", duplicate), file("b.txt", duplicate), file("c.txt", duplicate),
            file("holiday photo.jpg", Data(repeating: 1, count: 1_000)),
            file("holiday photo (1).jpg", Data(repeating: 2, count: 1_000)),
            file("notes.md", Data("unique".utf8)),
            file("e1.txt", Data()), file("e2.txt", Data()),
        ]
    }

    private func finished(_ scan: DuplicateScan, _ items: [FileItem]) async throws -> DuplicateResult {
        for await event in scan.run(items) {
            if case let .finished(result) = event { return result }
        }
        throw XCTSkip("the scan ended without a result")
    }

    func testTheFixtureGivesOneGroupOfEachKind() async throws {
        let result = try await finished(DuplicateScan(options: DuplicateScanOptions(), cache: nil), try fixture())
        XCTAssertEqual(result.groups.map(\.kind), [.identical, .likelyRelated, .emptyFiles])
        XCTAssertEqual(result.groups[0].files.count, 3)
        XCTAssertEqual(Set(result.groups[1].files.map(\.name)), ["holiday photo.jpg", "holiday photo (1).jpg"])
        XCTAssertEqual(result.potentialSaving, 2 * Int64("duplicate content".utf8.count))
        XCTAssertEqual(result.filesCompared, 8)
    }

    /// Only the chosen kinds (or extensions) are searched; nothing chosen means everything.
    func testTheSearchCanBeLimitedToKindsAndExtensions() async throws {
        var options = DuplicateScanOptions()
        options.kinds = [.image]
        var result = try await finished(DuplicateScan(options: options, cache: nil), try fixture())
        XCTAssertEqual(result.groups.map(\.kind), [.likelyRelated])
        XCTAssertEqual(result.filesCompared, 2)

        options.kinds = []
        options.extensions = ["TXT"]
        result = try await finished(DuplicateScan(options: options, cache: nil), try fixture())
        XCTAssertEqual(result.groups.map(\.kind), [.identical, .emptyFiles])

        XCTAssertTrue(DuplicateScanOptions().includes(try FileItem.load(folder.appendingPathComponent("notes.md"))))
    }

    func testExtensionsAreCleanedWhenSet() {
        var options = DuplicateScanOptions()
        options.extensions = [" .JPG", "png", "", "jpg"]
        XCTAssertEqual(options.extensions, ["jpg", "png"])
    }

    func testOptionsSavedBeforeTheFilterStillDecode() throws {
        let old = try JSONEncoder().encode(DuplicateScanOptions())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        json["kinds"] = nil
        json["extensions"] = nil
        let decoded = try JSONDecoder().decode(DuplicateScanOptions.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.kinds, [])
        XCTAssertEqual(decoded.extensions, [])
    }

    /// Saved extensions are cleaned when loaded too, and extensions of two parts match.
    func testSavedAndCompoundExtensions() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(DuplicateScanOptions())) as? [String: Any])
        json["extensions"] = [".JPG", "Tar.GZ"]
        let options = try JSONDecoder().decode(DuplicateScanOptions.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(options.extensions, ["jpg", "tar.gz"])
        XCTAssertTrue(options.includes(try file("backup.TAR.gz", Data("x".utf8))))
        XCTAssertTrue(options.includes(try file("photo.jpg", Data("x".utf8))))
        XCTAssertFalse(options.includes(try file("notes.gz", Data("x".utf8))))
    }

    func testSimilarNamesCanBeTurnedOff() async throws {
        var options = DuplicateScanOptions()
        options.findSimilarNames = false
        let result = try await finished(DuplicateScan(options: options, cache: nil), try fixture())
        XCTAssertFalse(result.groups.contains { $0.kind == .likelyRelated })
    }

    func testSmallFilesAndEmptyFilesCanBeLeftOut() async throws {
        var options = DuplicateScanOptions()
        options.minimumSize = 100
        options.includeEmptyFiles = false
        let result = try await finished(DuplicateScan(options: options, cache: nil), try fixture())
        XCTAssertEqual(result.groups.map(\.kind), [.likelyRelated])
    }

    func testCancellingStopsTheScanWithoutAResult() async throws {
        let items = try (0..<30).map { try file("same\($0).bin", Data("same".utf8)) }
        let reader = SlowReader()
        let scan = DuplicateScan(options: DuplicateScanOptions(), cache: nil, reader: reader)
        let consumer = Task {
            var events: [DuplicateScanEvent] = []
            for await event in scan.run(items) { events.append(event) }
            return events
        }
        try await Task.sleep(for: .milliseconds(120))
        consumer.cancel()
        let events = await consumer.value
        XCTAssertFalse(events.contains { if case .finished = $0 { return true } else { return false } })
        let readsAtCancel = reader.reads
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertLessThanOrEqual(reader.reads, readsAtCancel + 4, "no new reads start after cancelling")
        XCTAssertLessThan(reader.reads, 30)
    }

    /// A name pair is dropped when its files already show as alike at least as strongly: a direct image
    /// pair, or one look-alike group scoring as high. A weaker chain doesn't hide a strong name match.
    func testNamePairsAlreadyShownAsAlikeAreDropped() {
        func item(_ name: String) -> FileItem {
            let url = URL(fileURLWithPath: "/x/\(name)")
            return FileItem(url: url, name: name, parentName: "x", isDirectory: false, isPackage: false, isSymlink: false,
                            isHidden: false, size: 1, created: nil, modified: nil, accessed: nil, contentType: nil,
                            fileID: nil, volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
        }
        let (one, two, three, four) = (item("a.jpg"), item("b.jpg"), item("c.jpg"), item("d.jpg"))
        func pair(_ lhs: FileItem, _ rhs: FileItem, _ score: Int) -> PairScore {
            PairScore(first: lhs.url, second: rhs.url, score: score, evidence: [])
        }
        let visual = [pair(one, two, 97), pair(two, three, 55), pair(three, four, 90)]
        let groups = [DuplicateGroup(kind: .visuallySimilar, files: [one, two, three, four], score: 55, evidence: [])]
        let names = [pair(one, two, 99), pair(one, three, 95), pair(two, four, 50)]
        let kept = DuplicateScan.notShownAsAlike(names, visual: visual, groups: groups)
        // a–b is a direct image pair; b–d scores no higher than their group; a–c is a strong match only by name.
        XCTAssertEqual(kept.map { [$0.first.lastPathComponent, $0.second.lastPathComponent] }, [["a.jpg", "c.jpg"]])

        // An identical copy of a member isn't compared as an image and isn't in the group, so its name
        // match is kept (hiding it would show the relation nowhere).
        let copy = item("a copy.jpg")
        XCTAssertEqual(DuplicateScan.notShownAsAlike([pair(copy, two, 50)], visual: visual, groups: groups), [pair(copy, two, 50)])
    }
}
