import XCTest
@testable import FileCore
@testable import DuplicateEngine

/// Reads through the real hasher, counting calls and how many run at the same time.
private final class CountingReader: HashReader, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var fullReads = 0
    private(set) var partialReads = 0
    private(set) var maxConcurrent = 0
    private var running = 0
    let delay: TimeInterval

    init(delay: TimeInterval = 0) { self.delay = delay }

    private func enter() {
        lock.withLock { running += 1; maxConcurrent = max(maxConcurrent, running) }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
    }

    private func leave() { lock.withLock { running -= 1 } }

    func partial(_ url: URL, algorithm: HashAlgorithm) throws -> String {
        enter(); defer { leave() }
        lock.withLock { partialReads += 1 }
        return try FileHasher.partial(url, algorithm: algorithm)
    }

    func full(_ url: URL, algorithm: HashAlgorithm, isCancelled: () -> Bool) throws -> String {
        enter(); defer { leave() }
        lock.withLock { fullReads += 1 }
        return try FileHasher.full(url, algorithm: algorithm, isCancelled: isCancelled)
    }
}

final class ExactMatcherTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-exact-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ data: Data) throws -> FileItem {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return try FileItem.load(url)
    }

    private func groups(_ items: [FileItem], reader: any HashReader = SystemHashReader(),
                        cache: HashCache? = nil, concurrency: Int = 4) async throws -> ExactResult {
        try await ExactMatcher(algorithm: .sha256, cache: cache, concurrency: concurrency, reader: reader)
            .groups(items, progress: { _ in })
    }

    func testCopiesFormOneIdenticalGroupScoring100() async throws {
        let items = try ["a", "b", "c"].map { try file("\($0).txt", Data("same content".utf8)) }
            + [try file("other.txt", Data("different!!!".utf8))]
        let result = try await groups(items)
        XCTAssertEqual(result.groups.count, 1)
        let group = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(group.kind, .identical)
        XCTAssertEqual(group.score, 100)
        XCTAssertEqual(Set(group.files.map(\.name)), ["a.txt", "b.txt", "c.txt"])
        XCTAssertNotNil(group.hash)
        XCTAssertFalse(group.evidence.isEmpty)
    }

    func testSameSizeDifferentMiddleIsNotADuplicate() async throws {
        var bytes = Data(repeating: 3, count: 1 << 20)
        let first = try file("a.bin", bytes)
        bytes[512 * 1024] = 4
        let second = try file("b.bin", bytes)
        let result = try await groups([first, second])
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testEmptyFilesFormTheirOwnGroup() async throws {
        let items = try [file("e1", Data()), file("e2", Data()), file("x", Data("x".utf8))]
        let result = try await groups(items)
        XCTAssertEqual(result.groups.map(\.kind), [.emptyFiles])
        XCTAssertEqual(result.groups.first?.files.count, 2)
    }

    func testCloudPlaceholdersAreNeverRead() async throws {
        let reader = CountingReader()
        let real = try file("a.txt", Data("same".utf8))
        let copy = try file("b.txt", Data("same".utf8))
        let placeholder = FileItem(
            url: copy.url, name: copy.name, parentName: copy.parentName, isDirectory: false, isPackage: false,
            isSymlink: false, isHidden: false, size: copy.size, created: copy.created, modified: copy.modified,
            accessed: nil, contentType: copy.contentType, fileID: copy.fileID, volumeID: copy.volumeID,
            isReadable: true, isWritable: true, isCloudPlaceholder: true)
        let result = try await groups([real, placeholder], reader: reader)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(result.skippedPlaceholders, 1)
        XCTAssertEqual(reader.partialReads + reader.fullReads, 0)
    }

    func testAnUnreadableFileIsReportedAndTheRestStillGrouped() async throws {
        let items = try ["a", "b", "c"].map { try file("\($0).txt", Data("same".utf8)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: items[2].url.path)
        let result = try await groups(items)
        XCTAssertEqual(result.groups.first?.files.count, 2)
        XCTAssertEqual(result.issues.map(\.url), [items[2].url])
    }

    func testCachedHashesAreUsedWithoutReading() async throws {
        let cache = try HashCache(url: folder.appendingPathComponent("cache.sqlite"))
        let items = try ["a", "b"].map { try file("\($0).bin", Data(repeating: 9, count: 300_000)) }
        _ = try await groups(items, cache: cache)
        let reader = CountingReader()
        let result = try await groups(items, reader: reader, cache: cache)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(reader.partialReads + reader.fullReads, 0)
    }

    func testAtMostTheConfiguredNumberOfReadsRunAtOnce() async throws {
        let items = try (0..<12).map { try file("f\($0).bin", Data("content \($0 % 10)".utf8)) }
        let reader = CountingReader(delay: 0.02)
        _ = try await groups(items, reader: reader, concurrency: 3)
        XCTAssertLessThanOrEqual(reader.maxConcurrent, 3)
        XCTAssertGreaterThan(reader.maxConcurrent, 1, "reads do run in parallel")
    }

    func testCancellationStopsTheMatcher() async throws {
        let items = try (0..<40).map { try file("f\($0).bin", Data("same".utf8)) }
        let task = Task {
            try await ExactMatcher(algorithm: .sha256, cache: nil, concurrency: 2, reader: CountingReader(delay: 0.05))
                .groups(items, progress: { _ in })
        }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected a cancellation")
        } catch is CancellationError {}
    }

    /// Review finding: the quick check reports what it read, not the files' whole size.
    func testTheQuickCheckCountsOnlyTheBytesItReads() async throws {
        let size = 4 * 1_048_576
        var first = Data(count: size), second = Data(count: size)
        first[0] = 1
        second[0] = 2 // differ at the start, so only the quick check reads them
        let items = [try file("a.bin", first), try file("b.bin", second)]
        let seen = Recorded()
        _ = try await ExactMatcher(algorithm: .sha256, cache: nil, concurrency: 2)
            .groups(items, progress: { seen.add($0) })
        let partial = seen.all.filter { $0.stage == .partial }
        XCTAssertEqual(partial.last?.bytes, Int64(2 * 2 * FileHasher.partialWindow))
        XCTAssertTrue(seen.all.allSatisfy { $0.stage == .partial })
    }
}

private final class Recorded: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [HashProgress] = []
    func add(_ progress: HashProgress) { lock.withLock { items.append(progress) } }
    var all: [HashProgress] { lock.withLock { items } }
}
