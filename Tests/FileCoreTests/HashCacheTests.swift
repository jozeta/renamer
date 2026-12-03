import XCTest
import SQLite3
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

    /// Review finding: a cache another connection has locked is waited for, not deleted as corrupt.
    func testALockedCacheIsWaitedForNotReplaced() throws {
        let file = try item("a.txt", "hello")
        try HashCache(url: cacheURL).store(file, algorithm: .sha256, partial: "p", full: "f")

        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(cacheURL.path, &other), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        let holder = other
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            sqlite3_exec(holder, "COMMIT", nil, nil, nil)
            sqlite3_close(holder)
        }
        let cache = try HashCache(url: cacheURL)
        XCTAssertEqual(cache.lookup(file, algorithm: .sha256)?.full, "f", "the cache was kept")
    }

    /// Review finding: files on a drive that isn't plugged in keep their cached hashes.
    func testRemoveMissingKeepsFilesOnVolumesThatArentMounted() throws {
        let cache = try HashCache(url: cacheURL)
        let real = try item("a.txt", "hello")
        let offline = URL(fileURLWithPath: "/Volumes/renamer-test-not-mounted-\(UUID().uuidString)/photo.jpg")
        let away = FileItem(url: offline, name: "photo.jpg", parentName: "x", isDirectory: false, isPackage: false,
                            isSymlink: false, isHidden: false, size: 5, created: nil, modified: real.modified,
                            accessed: nil, contentType: nil, fileID: 9, volumeID: "v", isReadable: true,
                            isWritable: true, isCloudPlaceholder: false)
        cache.store(real, algorithm: .sha256, partial: "p", full: "f")
        cache.store(away, algorithm: .sha256, partial: "p", full: "f")
        try FileManager.default.removeItem(at: real.url)
        XCTAssertEqual(cache.removeMissing(), 1)
        XCTAssertEqual(cache.lookup(away, algorithm: .sha256)?.full, "f")
    }

    // MARK: Perceptual hashes

    func testAPerceptualHashRoundTripsPerKind() throws {
        let file = try item("a.png", "pixels")
        let cache = try HashCache(url: cacheURL)
        cache.storePerceptual(file, kind: "dct", hash: .max)
        cache.storePerceptual(file, kind: "average", hash: 42)
        let reopened = try HashCache(url: cacheURL)
        XCTAssertEqual(reopened.perceptual(file, kind: "dct"), .max)
        XCTAssertEqual(reopened.perceptual(file, kind: "average"), 42)
        XCTAssertNil(reopened.perceptual(file, kind: "difference"))
        XCTAssertNil(reopened.lookup(file, algorithm: .sha256), "kept apart from content hashes")
    }

    func testAChangedImageIsNotServedItsOldPerceptualHash() throws {
        let file = try item("a.png", "pixels")
        let cache = try HashCache(url: cacheURL)
        cache.storePerceptual(file, kind: "dct", hash: 7)
        try Data("other pixels".utf8).write(to: file.url)
        XCTAssertNil(cache.perceptual(try FileItem.load(file.url), kind: "dct"))
    }

    func testRemoveMissingDropsPerceptualHashesOfGoneFiles() throws {
        let file = try item("a.png", "pixels")
        let cache = try HashCache(url: cacheURL)
        cache.storePerceptual(file, kind: "dct", hash: 7)
        try FileManager.default.removeItem(at: file.url)
        XCTAssertEqual(cache.removeMissing(), 1)
    }
}
