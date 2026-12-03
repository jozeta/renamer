import XCTest
@testable import FileCore

final class FileHasherTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-hash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testKnownVectors() throws {
        let abc = try file("abc", Data("abc".utf8))
        XCTAssertEqual(try FileHasher.full(abc, algorithm: .sha256),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(try FileHasher.full(abc, algorithm: .sha1), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(try FileHasher.full(abc, algorithm: .md5), "900150983cd24fb0d6963f7d28e17f72")
        let empty = try file("empty", Data())
        XCTAssertEqual(try FileHasher.full(empty, algorithm: .sha256),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    func testPartialHashMissesAChangeInTheMiddleButFullHashDoesNot() throws {
        var bytes = Data(repeating: 7, count: 1 << 20)
        let first = try file("a", bytes)
        bytes[512 * 1024] = 8
        let second = try file("b", bytes)
        XCTAssertEqual(try FileHasher.partial(first, algorithm: .sha256), try FileHasher.partial(second, algorithm: .sha256))
        XCTAssertNotEqual(try FileHasher.full(first, algorithm: .sha256), try FileHasher.full(second, algorithm: .sha256))
    }

    func testSmallFilesArePartiallyHashedWhole() throws {
        let one = try file("one", Data("same start, different end 1".utf8))
        let two = try file("two", Data("same start, different end 2".utf8))
        XCTAssertNotEqual(try FileHasher.partial(one, algorithm: .sha256), try FileHasher.partial(two, algorithm: .sha256))
    }

    func testCancellationStopsAFullHash() throws {
        let big = try file("big", Data(repeating: 1, count: 3 << 20))
        XCTAssertThrowsError(try FileHasher.full(big, algorithm: .sha256, isCancelled: { true })) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testMissingFileThrows() {
        XCTAssertThrowsError(try FileHasher.full(folder.appendingPathComponent("nope"), algorithm: .sha256))
    }
}
