import XCTest
@testable import FileCore

final class FileItemTests: XCTestCase {
    private var temp: TempDir!

    override func setUp() { temp = TempDir() }
    override func tearDown() { temp.remove() }

    func testLoadsPlainFile() throws {
        let url = temp.file("notes.txt", bytes: 10)
        let item = try FileItem.load(url)
        XCTAssertEqual(item.name, "notes.txt")
        XCTAssertEqual(item.size, 10)
        XCTAssertFalse(item.isDirectory)
        XCTAssertFalse(item.isSymlink)
        XCTAssertFalse(item.isHidden)
        XCTAssertNotNil(item.modified)
        XCTAssertNotNil(item.fileID)
        XCTAssertTrue(item.isReadable)
        XCTAssertFalse(item.isCloudPlaceholder)
        XCTAssertEqual(item.nameParts(), NameParts(stem: "notes", ext: "txt"))
    }

    func testKeepsDecomposedNameExactly() throws {
        let nfd = "a\u{030A}.txt" // "å" as a + combining ring
        let url = temp.file(nfd)
        let item = try FileItem.load(url)
        let onDisk = try XCTUnwrap(temp.names().first)
        XCTAssertEqual(Array(item.name.unicodeScalars), Array(onDisk.unicodeScalars))
    }

    func testDirectory() throws {
        let item = try FileItem.load(temp.dir("Folder"))
        XCTAssertTrue(item.isDirectory)
        XCTAssertEqual(item.size, 0)
    }

    func testSymlinkIsNotFollowed() throws {
        let target = temp.file("target.txt", bytes: 3)
        let link = temp.url.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let item = try FileItem.load(link)
        XCTAssertTrue(item.isSymlink)
        XCTAssertEqual(item.name, "link.txt")
    }

    func testHiddenFile() throws {
        XCTAssertTrue(try FileItem.load(temp.file(".secret")).isHidden)
    }

    func testMissingFileThrows() {
        XCTAssertThrowsError(try FileItem.load(temp.url.appendingPathComponent("nope")))
    }
}
