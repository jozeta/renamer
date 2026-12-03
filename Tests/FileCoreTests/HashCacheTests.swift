import XCTest
@testable import FileCore

final class HashCacheTests: XCTestCase {
    private var folder: URL!
    private var cacheURL: URL { folder.appendingPathComponent("cache.sqlite") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func item(_ name: String, _ text: String) throws -> FileItem {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return try FileItem.load(url)
    }

    func testRoundTripSurvivesReopening() throws {
        let file = try item("a.txt", "hello")
        try HashCache(url: cacheURL).store(file, algorithm: .sha256, partial: "p1", full: "f1")
        let reopened = try HashCache(url: cacheURL)
        XCTAssertEqual(reopened.lookup(file, algorithm: .sha256), CachedHashes(partial: "p1", full: "f1"))
        XCTAssertNil(reopened.lookup(file, algorithm: .md5))
    }

    func testStoringOnlyAPartialHashKeepsAnEarlierFullHash() throws {
        let file = try item("a.txt", "hello")
        let cache = try HashCache(url: cacheURL)
        cache.store(file, algorithm: .sha256, partial: "p1", full: "f1")
        cache.store(file, algorithm: .sha256, partial: "p1", full: nil)
        XCTAssertEqual(cache.lookup(file, algorithm: .sha256)?.full, "f1")
    }

    func testAChangedFileIsNotServedFromTheCache() throws {
        let original = try item("a.txt", "hello")
        let cache = try HashCache(url: cacheURL)
        cache.store(original, algorithm: .sha256, partial: "p1", full: "f1")

        let longer = try item("a.txt", "hello, world")
        XCTAssertNil(cache.lookup(longer, algorithm: .sha256), "size changed")

        let sameSize = try item("a.txt", "HELLO")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600)], ofItemAtPath: sameSize.url.path)
        XCTAssertNil(cache.lookup(try FileItem.load(sameSize.url), algorithm: .sha256), "modification date changed")
    }

    func testRemoveMissingDropsOnlyFilesThatAreGone() throws {
        let kept = try item("kept.txt", "1")
        let gone = try item("gone.txt", "2")
        let cache = try HashCache(url: cacheURL)
        cache.store(kept, algorithm: .sha256, partial: "k", full: nil)
        cache.store(gone, algorithm: .sha256, partial: "g", full: nil)
        try FileManager.default.removeItem(at: gone.url)
        XCTAssertEqual(cache.removeMissing(), 1)
        XCTAssertNotNil(cache.lookup(kept, algorithm: .sha256))
        XCTAssertEqual(cache.count, 1)
    }

    func testACorruptCacheFileIsReplaced() throws {
        try Data("this is not a database".utf8).write(to: cacheURL)
        let cache = try HashCache(url: cacheURL)
        let file = try item("a.txt", "hello")
        cache.store(file, algorithm: .sha256, partial: "p", full: "f")
        XCTAssertEqual(cache.lookup(file, algorithm: .sha256)?.full, "f")
    }
}
