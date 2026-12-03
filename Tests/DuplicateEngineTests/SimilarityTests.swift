import XCTest
import FileCore
@testable import DuplicateEngine

final class SimilarityTests: XCTestCase {
    func testLevenshtein() {
        XCTAssertEqual(Similarity.levenshtein("kitten", "sitting"), 1 - 3.0 / 7, accuracy: 1e-9)
        XCTAssertEqual(Similarity.levenshtein("same", "same"), 1)
        XCTAssertEqual(Similarity.levenshtein("", ""), 1)
        XCTAssertEqual(Similarity.levenshtein("abc", ""), 0)
        XCTAssertEqual(Similarity.levenshtein("åsa", "asa"), 1 - 1.0 / 3, accuracy: 1e-9, "characters, not bytes")
    }

    func testJaroWinkler() {
        XCTAssertEqual(Similarity.jaroWinkler("MARTHA", "MARHTA"), 0.961, accuracy: 0.001)
        XCTAssertEqual(Similarity.jaroWinkler("DIXON", "DICKSONX"), 0.813, accuracy: 0.001)
        XCTAssertEqual(Similarity.jaroWinkler("abc", "xyz"), 0)
        XCTAssertEqual(Similarity.jaroWinkler("same", "same"), 1)
    }

    func testTokenJaccard() {
        XCTAssertEqual(Similarity.tokenJaccard("holiday photo", "photo holiday 2"), 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(Similarity.tokenJaccard("", ""), 1)
    }
}

final class BlockingTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-block-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func items(_ names: [String]) throws -> [FileItem] {
        try names.map { name in
            let url = folder.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return try FileItem.load(url)
        }
    }

    func testFindsCopiesAndSimilarNames() throws {
        let files = try items(["report.pdf", "Report (1).pdf", "holiday photo.jpg", "holiday photo edited.jpg", "zebra.txt"])
        let pairs = Set(Blocking().candidatePairs(files).pairs)
        XCTAssertTrue(pairs.contains(CandidatePair(0, 1)))
        XCTAssertTrue(pairs.contains(CandidatePair(2, 3)))
        XCTAssertFalse(pairs.contains { $0.first == 4 || $0.second == 4 })
    }

    func testPairsAreUniqueAndNeverAnItemWithItself() throws {
        // Same stem and same first token: one pair, listed once.
        let result = Blocking().candidatePairs(try items(["notes.txt", "Notes copy.txt"]))
        XCTAssertEqual(result.pairs, [CandidatePair(0, 1)])
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testAHugeBlockIsLimitedWithAWarning() throws {
        let names = (0..<2_000).map { String(format: "IMG_%04d.jpg", $0) }
        let result = Blocking(maxBlockSize: 500, window: 20).candidatePairs(try items(names))
        XCTAssertFalse(result.warnings.isEmpty)
        XCTAssertLessThanOrEqual(result.pairs.count, 2_000 * 20)
        XCTAssertTrue(result.pairs.allSatisfy { $0.first < $0.second })
    }
}
