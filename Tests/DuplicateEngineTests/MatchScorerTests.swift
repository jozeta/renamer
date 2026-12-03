import XCTest
@testable import FileCore
@testable import DuplicateEngine

final class MatchScorerTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    /// A file that need not exist: scoring only looks at metadata.
    private func item(_ name: String, size: Int64, modified: Date? = nil, folder: String = "/test") -> FileItem {
        FileItem(url: URL(fileURLWithPath: folder + "/" + name), name: name, parentName: "test", isDirectory: false,
                 isPackage: false, isSymlink: false, isHidden: false, size: size, created: nil,
                 modified: modified, accessed: nil, contentType: nil, fileID: nil, volumeID: nil,
                 isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    private let scorer = MatchScorer(ScoringConfiguration())

    private func score(_ lhs: FileItem, _ rhs: FileItem, metadata: [String: ImageMetadata] = [:]) -> PairScore? {
        scorer.score(lhs, rhs, metadata: { metadata[$0.lastPathComponent] })
    }

    /// A scan works out each file's stem once; the score must be exactly the same as without.
    func testPrecomputedStemsGiveTheSameScore() {
        let pairs = [("report.pdf", "Report (1).pdf"), ("holiday photo.jpg", "holiday photos.jpg"), ("IMG_0001.jpg", "IMG_0002.jpg")]
        for (left, right) in pairs {
            let lhs = item(left, size: 5_000, modified: day), rhs = item(right, size: 5_010, modified: day)
            let stems = MatchScorer.Stems(NameNormalizer.copyStem(left), NameNormalizer.copyStem(right))
            XCTAssertEqual(scorer.score(lhs, rhs, stems: stems, metadata: { _ in nil }), score(lhs, rhs), "\(left) / \(right)")
        }
    }

    func testSameNameAndSizeScoresVeryHighButNever100() throws {
        let pair = try XCTUnwrap(score(item("report.pdf", size: 5_000, modified: day),
                                       item("Report (1).pdf", size: 5_000, modified: day, folder: "/other")))
        XCTAssertGreaterThanOrEqual(pair.score, 90)
        XCTAssertLessThanOrEqual(pair.score, 99)
        let criteria = pair.evidence.map(\.criterion)
        XCTAssertTrue(criteria.contains("Name"))
        XCTAssertTrue(criteria.contains("Size"))
    }

    func testASimilarNameAloneIsOnlyPossible() throws {
        let pair = try XCTUnwrap(score(item("holiday photos summer.jpg", size: 1_000),
                                       item("holiday photo summer.png", size: 900_000)))
        XCTAssertTrue((50...74).contains(pair.score), "\(pair.score)")
    }

    func testUnrelatedFilesAreNotAMatch() {
        XCTAssertNil(score(item("invoice.pdf", size: 10), item("beach.jpg", size: 99_999)))
    }

    func testANumberedSeriesIsNotSimilar() {
        XCTAssertNil(score(item("IMG_0001.jpg", size: 3_000_000), item("IMG_0002.jpg", size: 3_100_000)))
        XCTAssertNil(score(item("Chapter 1.pdf", size: 100), item("Chapter 2.pdf", size: 120)))
    }

    func testEverySignalTogetherIsStillAt99() throws {
        let image = ImageMetadata(captureDate: day, cameraMake: "Canon", cameraModel: "R5", pixelWidth: 4032, pixelHeight: 3024)
        let pair = try XCTUnwrap(score(item("beach.jpg", size: 5_000, modified: day), item("beach copy.jpg", size: 5_000, modified: day),
                                       metadata: ["beach.jpg": image, "beach copy.jpg": image]))
        XCTAssertEqual(pair.score, 99)
        XCTAssertTrue(pair.evidence.contains { $0.observed.contains("4032×3024") }, "\(pair.evidence)")
    }

    func testCategories() {
        XCTAssertEqual(ScoreCategory(100), .exact)
        XCTAssertEqual(ScoreCategory(95), .veryHigh)
        XCTAssertEqual(ScoreCategory(80), .high)
        XCTAssertEqual(ScoreCategory(60), .possible)
        XCTAssertEqual(ScoreCategory(30), .low)
    }
}

final class GroupingTests: XCTestCase {
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/test/" + name) }

    private func item(_ name: String) -> FileItem {
        FileItem(url: url(name), name: name, parentName: "test", isDirectory: false, isPackage: false,
                 isSymlink: false, isHidden: false, size: 1, created: nil, modified: nil, accessed: nil,
                 contentType: nil, fileID: nil, volumeID: nil, isReadable: true, isWritable: true,
                 isCloudPlaceholder: false)
    }

    private func pair(_ lhs: String, _ rhs: String, _ score: Int) -> PairScore {
        PairScore(first: url(lhs), second: url(rhs), score: score,
                  evidence: [Evidence(criterion: "Name", observed: "\(lhs) ~ \(rhs)", contribution: score)])
    }

    private var items: [URL: FileItem] {
        Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { (url($0), item($0)) })
    }

    func testAChainIsOneGroupShowingItsWeakestLink() throws {
        let groups = Grouping.likelyRelated([pair("a", "b", 90), pair("b", "c", 60), pair("d", "e", 80)], items: items)
        XCTAssertEqual(groups.count, 2)
        let chain = try XCTUnwrap(groups.first { $0.files.count == 3 })
        XCTAssertEqual(chain.score, 60)
        XCTAssertEqual(chain.kind, .likelyRelated)
        XCTAssertEqual(chain.pairs.count, 2)
        XCTAssertEqual(chain.evidence.first?.observed, "b ~ c", "the explanation is the weakest pair's")
    }

    func testPairsInsideOneIdenticalGroupAreLeftOut() {
        let identical = DuplicateGroup(kind: .identical, files: [item("a"), item("b")], score: 100, evidence: [])
        let groups = Grouping.likelyRelated([pair("a", "b", 95), pair("b", "c", 70)], items: items, identical: [identical])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].files.map(\.name)), ["b", "c"], "b is still related to c")
    }
}
