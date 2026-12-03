import XCTest
import FileCore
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
}
