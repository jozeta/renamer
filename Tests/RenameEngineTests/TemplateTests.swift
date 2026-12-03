import XCTest
import FileCore
@testable import RenameEngine

final class TemplateTests: XCTestCase {
    private var folder: URL!
    private let utc = TimeZone(identifier: "UTC")!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("renamer-template-\(UUID().uuidString)/Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func item(_ name: String, created: String = "2026-12-03T08:30:15Z",
                      modified: String = "2026-12-04T09:00:00Z") throws -> FileItem {
        let url = folder.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        try FileManager.default.setAttributes([.creationDate: date(created), .modificationDate: date(modified)],
                                              ofItemAtPath: url.path)
        return try FileItem.load(url)
    }

    private func context(exif: ImageMetadata? = nil) -> RenameContext {
        RenameContext(now: date("2026-12-03T10:00:00Z"), timeZone: utc, imageMetadata: { _ in exif })
    }

    private func render(_ template: String, _ item: FileItem, counter: Int = 1,
                        exif: ImageMetadata? = nil) throws -> (text: String, warnings: [String]) {
        let parsed = try Template(parsing: template)
        let values = TokenValues(item: item, stem: item.nameParts().stem, counter: counter)
        return parsed.render(values, context(exif: exif))
    }

    func testTheSpecExample() throws {
        let result = try render("{created:yyyy-MM-dd}_{parent}_{counter:000}_{name}", item("Holiday.jpg"))
        XCTAssertEqual(result.text, "2026-12-03_Photos_001_Holiday")
        XCTAssertTrue(result.warnings.isEmpty)
    }

    func testDateParts() throws {
        let file = try item("a.txt")
        XCTAssertEqual(try render("{year}{month}{day}-{hour}{minute}{second}", file).text, "20261203-083015")
        XCTAssertEqual(try render("{modified}", file).text, "2026-12-04")
        XCTAssertEqual(try render("{now:yyyyMMdd_HHmm}", file).text, "20261203_1000")
        XCTAssertEqual(try render("{date}_{time}", file).text, "2026-12-03_10-00-00")
    }

    func testNameTokens() throws {
        let file = try item("archive.tar.gz")
        XCTAssertEqual(try render("{name}|{filename}|{ext}|{extension}|{parent.name}", file).text,
                       "archive|archive.tar.gz|tar.gz|tar.gz|Photos")
        XCTAssertEqual(try render("{NAME}", file).text, "archive", "token names ignore case")
    }

    func testCounterPadding() throws {
        let file = try item("a.txt")
        XCTAssertEqual(try render("{counter}", file, counter: 7).text, "007", "default padding is 3")
        XCTAssertEqual(try render("{counter:0}", file, counter: 7).text, "7")
        XCTAssertEqual(try render("{counter:00000}", file, counter: 42).text, "00042")
    }

    func testLiteralBraces() throws {
        XCTAssertEqual(try render("{{literal}}", item("a.txt")).text, "{literal}")
    }

    func testExifTokens() throws {
        let exif = ImageMetadata(captureDate: date("2024-06-21T14:05:09Z"), cameraMake: "Canon", cameraModel: "EOS R6")
        let result = try render("{exif.date:yyyy-MM-dd}_{exif.camera}_{exif.model}", item("IMG.jpg"), exif: exif)
        XCTAssertEqual(result.text, "2024-06-21_Canon_EOS R6")
    }

    func testMissingExifRendersEmptyWithAWarning() throws {
        let result = try render("{exif.date}x", item("notes.txt"))
        XCTAssertEqual(result.text, "x")
        XCTAssertEqual(result.warnings.count, 1)
        XCTAssertTrue(result.warnings[0].contains("notes.txt"))
    }

    func testDefaultDateFormatFromTheContext() throws {
        let file = try item("a.txt")
        var context = context()
        context.defaultDateFormat = "yyyyMMdd"
        let values = TokenValues(item: file, stem: "a", counter: 1)
        XCTAssertEqual(try Template(parsing: "{created}|{date}|{created:yyyy}").render(values, context).text,
                       "20261203|20261203|2026", "an explicit format still wins; {time} is unaffected")
    }

    func testParseErrors() {
        XCTAssertEqual(parseError("{bogus}"), .unknownToken("bogus", position: 0))
        XCTAssertEqual(parseError("ab{created"), .unclosedBrace(position: 2))
        XCTAssertEqual(parseError("{created:yyyy/MM}"), .badFormat("yyyy/MM", position: 0))
        XCTAssertEqual(parseError("{counter:abc}"), .badFormat("abc", position: 0))
        XCTAssertFalse(TemplateError.unknownToken("x", position: 0).message.isEmpty)
    }

    private func parseError(_ text: String) -> TemplateError? {
        do {
            _ = try Template(parsing: text)
            return nil
        } catch {
            return error
        }
    }

    /// Review finding: URL can hand back a decomposed (NFD) folder name; new names must use the stored form.
    func testParentUsesTheFolderNameAsStored() throws {
        let nfc = "\u{00C5}re"
        // mkdir stores the name as given; Foundation's createDirectory(at:) would store it decomposed.
        XCTAssertEqual(mkdir(folder.path + "/" + nfc, 0o755), 0)
        let listed = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let inside = try XCTUnwrap(listed.first).appendingPathComponent("a.txt")
        FileManager.default.createFile(atPath: inside.path, contents: Data("x".utf8))
        let item = try FileItem.load(inside)
        let text = try render("{parent}", item).text
        XCTAssertEqual(Array(text.unicodeScalars), Array(nfc.unicodeScalars))
    }
}
