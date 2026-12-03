import XCTest
import UniformTypeIdentifiers
import FileCore
@testable import DuplicateEngine

final class PerceptualHashTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func hashes(_ url: URL) throws -> [PerceptualAlgorithm: UInt64] {
        var result: [PerceptualAlgorithm: UInt64] = [:]
        for algorithm in PerceptualAlgorithm.allCases {
            result[algorithm] = try PerceptualHash.hash(ImagePixels.grayscale(url, side: algorithm.side), algorithm)
        }
        return result
    }

    private func assertAlike(_ lhs: URL, _ rhs: URL, within bits: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let left = try hashes(lhs), right = try hashes(rhs)
        for algorithm in PerceptualAlgorithm.allCases {
            let distance = PerceptualHash.distance(left[algorithm]!, right[algorithm]!)
            XCTAssertLessThanOrEqual(distance, bits, "\(algorithm)", file: file, line: line)
        }
    }

    private func original() throws -> URL {
        try TestImages.write(TestImages.draw(.harbour, width: 400, height: 300), to: folder.appendingPathComponent("harbour.png"))
    }

    func testASmallerCopyHashesAlike() throws {
        let small = try TestImages.write(TestImages.draw(.harbour, width: 100, height: 75),
                                         to: folder.appendingPathComponent("small.png"))
        try assertAlike(original(), small, within: 4)
    }

    func testARecompressedJPEGHashesAlike() throws {
        let jpeg = try TestImages.write(TestImages.draw(.harbour, width: 400, height: 300),
                                        to: folder.appendingPathComponent("harbour.jpg"), type: .jpeg, quality: 0.5)
        try assertAlike(original(), jpeg, within: 6)
    }

    func testARotatedPhotoHashesLikeItsUprightCopy() throws {
        let upright = try TestImages.draw(.harbour, width: 400, height: 300)
        let turned = try TestImages.write(TestImages.storedForOrientation6(upright),
                                          to: folder.appendingPathComponent("turned.png"), orientation: 6)
        try assertAlike(original(), turned, within: 4)
    }

    func testAnUnrelatedImageIsFarApart() throws {
        let forest = try TestImages.write(TestImages.draw(.forest, width: 400, height: 300),
                                          to: folder.appendingPathComponent("forest.png"))
        let left = try hashes(original()), right = try hashes(forest)
        XCTAssertGreaterThanOrEqual(PerceptualHash.distance(left[.dct]!, right[.dct]!), 20)
    }

    func testAFlatImageGivesAHashWithoutCrashing() {
        let flat = [Float](repeating: 0.5, count: 32 * 32)
        for algorithm in PerceptualAlgorithm.allCases {
            let pixels = Array(flat.prefix(algorithm.side * algorithm.side))
            XCTAssertEqual(PerceptualHash.hash(pixels, algorithm), PerceptualHash.hash(pixels, algorithm))
        }
    }

    func testDistanceCountsDifferingBits() {
        XCTAssertEqual(PerceptualHash.distance(0, .max), 64)
        XCTAssertEqual(PerceptualHash.distance(0b1011, 0b0001), 2)
        XCTAssertEqual(PerceptualHash.distance(42, 42), 0)
    }
}
