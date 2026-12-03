import XCTest
import FileCore
import RenameEngine
import DuplicateEngine

/// 100,000 generated files: scan, preview and duplicate scan against the budgets in
/// docs/performance.md. Slow and disk-heavy (about 170 MB), so it runs only with RENAMER_PERF=1:
///
///     RENAMER_PERF=1 swift test --filter PerformanceTests
final class LargeCollectionTests: XCTestCase {
    static let folders = 1_000
    static let perFolder = 100

    private var root: URL!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RENAMER_PERF"] == "1", "set RENAMER_PERF=1 to run")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// Series, numbered copies, Swedish names (half stored decomposed), sizes 0…2 KiB with one
    /// file in a hundred at 64 KiB, and 2 % exact copies of another file. Content is unique per
    /// file from the first byte, so only the copies get past the partial hash.
    private func generate() {
        let base = root.path
        DispatchQueue.concurrentPerform(iterations: Self.folders) { folder in
            let path = base + "/folder \(folder)"
            mkdir(path, 0o755)
            for index in 0..<Self.perFolder {
                let number = folder * Self.perFolder + index
                let name: String
                switch number % 5 {
                case 0: name = "IMG_\(String(format: "%05d", number)).jpg"
                case 1: name = "Report \(number / 2)\(number % 10 == 1 ? "" : " (1)").txt"
                case 2: name = "Sjöbod på ön \(number).txt"
                case 3: name = "Sjöbod på ön \(number).txt".decomposedStringWithCanonicalMapping
                default: name = "notes_\(number) draft.md"
                }
                // 2 % are copies of the file before them in the folder.
                let source = number % 50 == 49 ? number - 1 : number
                let size = source % 100 == 0 ? 65_536 : (source * 7_919) % 2_049
                var bytes = [UInt8](repeating: 0, count: size)
                withUnsafeBytes(of: UInt64(source).littleEndian) { seed in
                    for offset in 0..<min(size, 8) { bytes[offset] = seed[offset] }
                }
                for offset in stride(from: 8, to: size, by: 1) { bytes[offset] = UInt8(truncatingIfNeeded: offset &* 31 &+ source) }
                FileManager.default.createFile(atPath: path + "/" + name, contents: Data(bytes))
            }
        }
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func peakMemoryMB() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_maxrss) / 1_048_576 // bytes on macOS
    }

    func testLargeCollection() async throws {
        let clock = ContinuousClock()
        let generated = clock.measure { generate() }
        print("perf: generated \(Self.folders * Self.perFolder) files in \(seconds(generated)) s")

        // 1. Scan with metadata.
        var items: [FileItem] = []
        let scanned = await clock.measure {
            for await event in Scanner(options: ScanOptions()).scan([root]) {
                if case let .items(batch) = event { items += batch }
            }
        }
        let files = items.filter { !$0.isDirectory }
        print("perf: scan \(seconds(scanned)) s, \(files.count) files, peak \(Int(peakMemoryMB())) MB")
        XCTAssertEqual(files.count, Self.folders * Self.perFolder)

        // 2. Preview of a 5-step pipeline, then validation.
        var numbering = NumberOptions()
        numbering.padding = 5
        let pipeline = Pipeline(steps: [
            RenameStep(kind: .replace(find: "IMG_", with: "", occurrence: .all, caseSensitive: true)),
            RenameStep(kind: .changeCase(.lower)),
            RenameStep(kind: .replaceSpaces(with: "_")),
            RenameStep(kind: .regex(RegexOptions(pattern: "^(\\d+)", replacement: "photo-$1"))),
            RenameStep(kind: .number(numbering)),
        ])
        var proposals: [RenameProposal] = []
        var raw: [RenameProposal] = []
        let applied = clock.measure {
            raw = PipelineEngine.apply(pipeline, to: files, context: RenameContext(imageMetadata: { _ in nil }))
        }
        let validated = clock.measure { proposals = Validator.validate(raw, protected: ProtectedPaths(rules: [])) }
        let previewed = applied + validated
        print("perf: preview \(seconds(applied)) s + validation \(seconds(validated)) s, peak \(Int(peakMemoryMB())) MB")
        XCTAssertEqual(proposals.count, files.count)

        // 3. Duplicate scan: exact and names, images off.
        var options = DuplicateScanOptions()
        options.findSimilarImages = false
        var result: DuplicateResult?
        let duplicates = await clock.measure {
            for await event in DuplicateScan(options: options, cache: nil).run(files) {
                if case let .finished(finished) = event { result = finished }
            }
        }
        let found = try XCTUnwrap(result)
        let identical = found.groups.filter { $0.kind == .identical }.count
        let related = found.groups.filter { $0.kind == .likelyRelated }.count
        print("perf: duplicate scan \(seconds(duplicates)) s, \(identical) identical groups, \(related) related, "
              + "\(found.warnings.count) warnings: \(found.warnings.prefix(3))")
        print("perf: peak memory \(Int(peakMemoryMB())) MB")

        XCTAssertGreaterThanOrEqual(identical, 1_990) // a copy of an empty file is in the empty group
        XCTAssertLessThanOrEqual(found.warnings.count, 5, "no storm of block warnings")
        XCTAssertLessThan(seconds(scanned), 15)
        XCTAssertLessThan(seconds(previewed), 3)
        XCTAssertLessThan(seconds(duplicates), 60)
        XCTAssertLessThan(peakMemoryMB(), 1_500, "peak memory")
    }
}
