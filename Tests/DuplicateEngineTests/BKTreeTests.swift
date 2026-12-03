import XCTest
@testable import DuplicateEngine

final class BKTreeTests: XCTestCase {
    /// A fixed sequence, so a failure can be repeated.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    func testFindsExactlyWhatALinearSearchFinds() {
        var random = SplitMix(state: 1)
        var hashes = (0..<2_000).map { _ in random.next() }
        // Near neighbours of a few, so small distances have matches too.
        for index in 0..<50 { hashes.append(hashes[index] ^ (1 << UInt64(index % 64)) ^ (1 << UInt64((index * 7) % 64))) }
        var tree = BKTree<Int>()
        for (index, hash) in hashes.enumerated() { tree.insert(hash, index) }

        for query in hashes.prefix(40) {
            for distance in [0, 5, 12] {
                let expected = hashes.indices.filter { PerceptualHash.distance(hashes[$0], query) <= distance }
                let found = tree.within(distance, of: query)
                XCTAssertEqual(found.map(\.value).sorted(), expected, "distance \(distance)")
                XCTAssertTrue(found.allSatisfy { $0.distance == PerceptualHash.distance(hashes[$0.value], query) })
            }
        }
    }

    func testEqualHashesAreAllKept() {
        var tree = BKTree<String>()
        tree.insert(9, "a")
        tree.insert(9, "b")
        XCTAssertEqual(tree.within(0, of: 9).map(\.value).sorted(), ["a", "b"])
        XCTAssertTrue(BKTree<String>().within(64, of: 0).isEmpty)
    }
}
