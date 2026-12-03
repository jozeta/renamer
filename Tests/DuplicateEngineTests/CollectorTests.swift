import XCTest
import FileCore
@testable import DuplicateEngine

final class CollectorTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-collect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func file(_ name: String) throws -> FileItem {
        let url = folder.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return try FileItem.load(url)
    }

    func testHardLinksAreOneFile() throws {
        let original = try file("a.txt")
        let linkPath = folder.appendingPathComponent("b.txt").path
        XCTAssertEqual(link(original.url.path, linkPath), 0)
        let linked = try FileItem.load(URL(fileURLWithPath: linkPath))
        XCTAssertEqual(Collector.unique([original, linked]).map(\.name), ["a.txt"])
    }

    func testTheSameFileListedTwiceCountsOnce() throws {
        let item = try file("a.txt")
        XCTAssertEqual(Collector.unique([item, item]).count, 1)
    }

    func testFoldersAreLeftOut() throws {
        let sub = folder.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        XCTAssertEqual(Collector.unique([try FileItem.load(sub), try file("a.txt")]).map(\.name), ["a.txt"])
    }

    /// Review finding: a symlink is not a copy of the file it points to.
    func testSymlinksAreLeftOut() throws {
        let original = try file("song.mp3")
        let linkURL = folder.appendingPathComponent("song link.mp3")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: original.url)
        let linked = try FileItem.load(linkURL)
        XCTAssertTrue(linked.isSymlink)
        XCTAssertEqual(Collector.unique([original, linked]).map(\.name), ["song.mp3"])
    }

    /// Review finding: packages are not compared, so they aren't counted as compared either.
    func testPackagesAreLeftOut() throws {
        let app = folder.appendingPathComponent("Tool.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let package = try FileItem.load(app)
        XCTAssertTrue(package.isPackage)
        XCTAssertEqual(Collector.unique([package, try file("a.txt")]).map(\.name), ["a.txt"])
    }

    func testNormalizedNames() {
        XCTAssertEqual(NameNormalizer.stem("Résumé (1).PDF"), "resume")
        XCTAssertEqual(NameNormalizer.stem("IMG_0001 copy 2.jpg"), "img 0001")
        XCTAssertEqual(NameNormalizer.stem("report-final_v2.docx"), "report final v2")
        XCTAssertEqual(NameNormalizer.stem("photo_001.jpg"), "photo")
        XCTAssertEqual(NameNormalizer.stem("Notes - Copy.txt"), "notes")
        XCTAssertEqual(NameNormalizer.stem("Ölstuga  2024.tar.gz"), "olstuga 2024")
        XCTAssertEqual(NameNormalizer.stem("2024.jpg"), "2024", "a name that is only a number keeps it")
    }

    func testCopyStemKeepsNumberedNamesApart() {
        XCTAssertEqual(NameNormalizer.copyStem("Chapter_1.pdf"), "chapter 1")
        XCTAssertNotEqual(NameNormalizer.copyStem("Chapter_1.pdf"), NameNormalizer.copyStem("Chapter_2.pdf"))
        XCTAssertEqual(NameNormalizer.copyStem("Chapter_1 (2).pdf"), "chapter 1")
        XCTAssertEqual(NameNormalizer.copyStem("Chapter_1 copy.pdf"), "chapter 1")
    }
}
