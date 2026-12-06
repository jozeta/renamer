import XCTest
import FileCore
@testable import RenameEngine

final class PipelineTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-pipeline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func items(_ paths: [String], sizes: [Int]? = nil) throws -> [FileItem] {
        try paths.enumerated().map { index, path in
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: Data(count: sizes?[index] ?? 1))
            return try FileItem.load(url)
        }
    }

    private let context = RenameContext(now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!,
                                        imageMetadata: { _ in nil })

    private func names(_ pipeline: Pipeline, _ items: [FileItem]) -> [String] {
        PipelineEngine.apply(pipeline, to: items, context: context).map(\.newName)
    }

    private func step(_ kind: RenameStep.Kind, target: StepTarget = .name) -> RenameStep {
        RenameStep(target: target, kind: kind)
    }

    /// A pattern that backtracks without end (here hours on a 41-character name) stops with an error
    /// instead of hanging the preview; presets from other people can carry such a pattern.
    func testARegexThatTakesTooLongStopsThePreviewWithAnError() throws {
        let files = try items([String(repeating: "a", count: 40) + "-.txt", "b.txt"])
        let pipeline = Pipeline(steps: [step(.regex(RegexOptions(pattern: #"^(\w+\s?)*$"#, replacement: "x")))])
        let start = Date()
        let proposals = PipelineEngine.apply(pipeline, to: files, context: context)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        for proposal in proposals {
            guard case let .error(message) = proposal.status else { return XCTFail("\(proposal.status)") }
            XCTAssertTrue(message.contains("takes too long"), message)
            XCTAssertEqual(proposal.newName, proposal.item.name)
        }
    }

    /// A preview that a newer one replaces stops between files and inside a long search.
    func testACancelledPreviewStopsAtOnce() async throws {
        let files = try items((0..<20).map { "\(String(repeating: "a", count: 40))\($0)-.txt" })
        let pipeline = Pipeline(steps: [step(.regex(RegexOptions(pattern: #"^(\w+\s?)*$"#, replacement: "x")))])
        let context = context
        let start = Date()
        let work = Task.detached { PipelineEngine.apply(pipeline, to: files, context: context) }
        work.cancel() // uncancelled, this takes 20 × 250 ms
        let proposals = await work.value
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        XCTAssertEqual(proposals.map(\.status), Array(repeating: .error("Cancelled"), count: 20))
    }

    /// Settings load gives repeated step ids new ones, so the editor can tell the steps apart.
    func testRepeatedStepIDsGetNewOnes() {
        let upper = step(.changeCase(.upper))
        let unique = Pipeline(steps: [upper, upper, step(.trim)]).withUniqueIDs()
        XCTAssertEqual(Set(unique.steps.map(\.id)).count, 3)
        XCTAssertEqual(unique.steps[0].id, upper.id, "the first keeps its id")
    }

    /// Steps decoded from settings could share an id; the preview must not trap on that.
    func testStepsSharingAnIdStillRun() throws {
        let upper = step(.changeCase(.upper))
        XCTAssertEqual(names(Pipeline(steps: [upper, upper]), try items(["b.txt"])), ["B.txt"])
        // Each keeps its own settings: one id must not make both steps use the last one's expression.
        var second = step(.regex(RegexOptions(pattern: "x", replacement: "y")))
        let first = step(.regex(RegexOptions(pattern: "a", replacement: "b")))
        second.id = first.id
        XCTAssertEqual(names(Pipeline(steps: [first, second]), try items(["ax.txt"])), ["by.txt"])
        // And a problem names the right step.
        var broken = step(.regex(RegexOptions(pattern: "(", replacement: "")))
        broken.id = first.id
        let proposals = PipelineEngine.apply(Pipeline(steps: [first, broken]), to: try items(["c.txt"]), context: context)
        guard case let .error(message) = proposals[0].status else { return XCTFail("\(proposals[0].status)") }
        XCTAssertTrue(message.hasPrefix("Step 2:"), message)
    }

    func testTheSpecExamplePipeline() throws {
        var number = NumberOptions()
        number.padding = 3
        let pipeline = Pipeline(steps: [
            step(.removeText("IMG_", occurrence: .first, caseSensitive: true)),
            step(.regex(RegexOptions(pattern: #"^(\d{4})(\d{2})(\d{2}) "#, replacement: "$1-$2-$3_"))),
            step(.changeCase(.lower)),
            step(.replaceSpaces(with: "_")),
            step(.number(number)),
            step(.changeCase(.lower), target: .ext),
        ])
        let files = try items(["IMG_20240621 Beach.JPG", "IMG_20240622 Hike Day.JPG"])
        XCTAssertEqual(names(pipeline, files), ["2024-06-21_beach_001.jpg", "2024-06-22_hike_day_002.jpg"])
    }

    func testNumberingOptions() throws {
        var number = NumberOptions()
        number.start = 10
        number.increment = 5
        number.padding = 4
        number.position = .prefix
        number.separator = " - "
        let files = try items(["b.txt", "a.txt", "c.txt"])
        XCTAssertEqual(names(Pipeline(steps: [step(.number(number))]), files),
                       ["0015 - b.txt", "0010 - a.txt", "0020 - c.txt"], "numbered in natural name order")
    }

    func testNaturalSortPutsTwoBeforeTen() throws {
        let files = try items(["file10.txt", "file2.txt"])
        var number = NumberOptions()
        number.padding = 1
        XCTAssertEqual(names(Pipeline(steps: [step(.number(number))]), files), ["file10_2.txt", "file2_1.txt"])
    }

    func testResetPerFolder() throws {
        var number = NumberOptions()
        number.resetPerFolder = true
        number.padding = 2
        let files = try items(["A/x.txt", "A/y.txt", "B/z.txt"])
        XCTAssertEqual(names(Pipeline(steps: [step(.number(number))]), files), ["x_01.txt", "y_02.txt", "z_01.txt"])
    }

    func testSortBySizeDescending() throws {
        var number = NumberOptions()
        number.padding = 1
        let files = try items(["small.txt", "big.txt"], sizes: [1, 100])
        let pipeline = Pipeline(steps: [step(.number(number))], sort: .size, ascending: false)
        XCTAssertEqual(names(pipeline, files), ["small_2.txt", "big_1.txt"])
    }

    func testDisabledStepsAreSkipped() throws {
        var disabled = step(.changeCase(.upper))
        disabled.isEnabled = false
        XCTAssertEqual(names(Pipeline(steps: [disabled]), try items(["a.txt"])), ["a.txt"])
    }

    func testTargets() throws {
        let files = try items(["archive.tar.gz", "Photo.JPG"])
        XCTAssertEqual(names(Pipeline(steps: [step(.changeCase(.upper), target: .filename)]), files),
                       ["ARCHIVE.TAR.GZ", "PHOTO.JPG"])
        XCTAssertEqual(names(Pipeline(steps: [step(.template("{name}-{counter}"))]), files),
                       ["archive-001.tar.gz", "Photo-002.JPG"])
        XCTAssertEqual(names(Pipeline(steps: [step(.insert(text: "_{counter:0}", at: .end))]), files),
                       ["archive_1.tar.gz", "Photo_2.JPG"])
    }

    func testInvalidStepMakesEveryProposalAnError() throws {
        let pipeline = Pipeline(steps: [step(.regex(RegexOptions(pattern: "([")))])
        let proposals = PipelineEngine.apply(pipeline, to: try items(["a.txt", "b.txt"]), context: context)
        XCTAssertEqual(proposals.count, 2)
        for proposal in proposals {
            guard case .error(let message) = proposal.status else { return XCTFail("expected error") }
            XCTAssertTrue(message.hasPrefix("Step 1:"), message)
            XCTAssertEqual(proposal.newName, proposal.item.name)
        }
    }

    func testRegexStepWithoutAPatternYetChangesNothing() throws {
        // A step just added, before anything is typed, must not turn every row into an error.
        let pipeline = Pipeline(steps: [step(.regex(RegexOptions(pattern: ""))), step(.regexExtract(RegexOptions(pattern: "")))])
        let proposals = PipelineEngine.apply(pipeline, to: try items(["a.txt"]), context: context)
        XCTAssertEqual(proposals.map(\.status), [.unchanged])
    }

    func testUnchangedAndOutputOrder() throws {
        let files = try items(["b.txt", "a.txt"])
        let proposals = PipelineEngine.apply(Pipeline(steps: [step(.replace(find: "a", with: "c", occurrence: .all, caseSensitive: true))]),
                                             to: files, context: context)
        XCTAssertEqual(proposals.map(\.item.name), ["b.txt", "a.txt"])
        XCTAssertEqual(proposals.map(\.status), [.unchanged, .ok])
        XCTAssertEqual(proposals.map(\.newName), ["b.txt", "c.txt"])
    }

    func testFoldersHaveNoExtension() throws {
        let folder = root.appendingPathComponent("Trip.2024")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let item = try FileItem.load(folder)
        XCTAssertEqual(names(Pipeline(steps: [step(.changeCase(.upper))]), [item]), ["TRIP.2024"])
    }

    func testTemplateWarningsReachTheProposal() throws {
        let proposals = PipelineEngine.apply(Pipeline(steps: [step(.template("{exif.date}{name}"))]),
                                             to: try items(["a.txt"]), context: context)
        XCTAssertEqual(proposals.first?.warnings.count, 1)
    }

    func testPipelineRoundTripsThroughJSON() throws {
        let pipeline = Pipeline(steps: [step(.number(NumberOptions())), step(.trim)], sort: .modified, ascending: false)
        XCTAssertEqual(try JSONDecoder().decode(Pipeline.self, from: JSONEncoder().encode(pipeline)), pipeline)
    }

    /// Review finding: Descending must reverse the order the files were added.
    func testSortByAddedDescending() throws {
        var number = NumberOptions()
        number.padding = 1
        let files = try items(["c.txt", "a.txt", "b.txt"])
        XCTAssertEqual(names(Pipeline(steps: [step(.number(number))], sort: .added, ascending: true), files),
                       ["c_1.txt", "a_2.txt", "b_3.txt"])
        XCTAssertEqual(names(Pipeline(steps: [step(.number(number))], sort: .added, ascending: false), files),
                       ["c_3.txt", "a_2.txt", "b_1.txt"])
    }

    /// Review finding: files without a date sort last in both directions.
    func testMissingDatesSortLastWhenDescending() throws {
        var number = NumberOptions()
        number.padding = 1
        let files = try items(["none.jpg", "old.jpg", "new.jpg"])
        let dates = ["old.jpg": Date(timeIntervalSince1970: 100), "new.jpg": Date(timeIntervalSince1970: 200)]
        let exif = RenameContext(now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!,
                                 imageMetadata: { url in dates[url.lastPathComponent].map { ImageMetadata(captureDate: $0) } })
        func numbered(ascending: Bool) -> [String] {
            let pipeline = Pipeline(steps: [step(.number(number))], sort: .exifDate, ascending: ascending)
            return PipelineEngine.apply(pipeline, to: files, context: exif).map(\.newName)
        }
        XCTAssertEqual(numbered(ascending: true), ["none_3.jpg", "old_1.jpg", "new_2.jpg"])
        XCTAssertEqual(numbered(ascending: false), ["none_3.jpg", "old_2.jpg", "new_1.jpg"])
    }
}
