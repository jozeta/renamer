import XCTest
import FileCore
@testable import RenameEngine

final class NewStepsTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_720_981_925) // 2024-07-14 18:32:05 UTC
    private let photo = "/Users/me/Pictures/Trip/Day 1/IMG_1.jpg"

    private func context(seed: UInt64 = 1) -> RenameContext {
        RenameContext(now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!, seed: seed,
                      imageMetadata: { url in
                          url.lastPathComponent == "IMG_1.jpg"
                              ? ImageMetadata(captureDate: Date(timeIntervalSince1970: 1_600_000_000), cameraMake: "Canon",
                                              cameraModel: "EOS R6", pixelWidth: 4032, pixelHeight: 3024)
                              : nil
                      })
    }

    private func run(_ kind: RenameStep.Kind, target: StepTarget = .name, on path: String? = nil, size: Int64 = 1,
                     seed: UInt64 = 1) -> RenameProposal {
        let item = FileItemFixtures.item(path ?? photo, size: size, created: created, modified: created)
        return PipelineEngine.apply(Pipeline(steps: [RenameStep(target: target, kind: kind)]), to: [item],
                                    context: context(seed: seed))[0]
    }

    private func name(_ kind: RenameStep.Kind, target: StepTarget = .name, on path: String? = nil, size: Int64 = 1,
                      seed: UInt64 = 1) -> String {
        run(kind, target: target, on: path, size: size, seed: seed).newName
    }

    // MARK: Insert values

    func testInsertDates() {
        XCTAssertEqual(name(.insertValue(.date(.created, format: "yyyy-MM-dd"), at: .start, separator: " ")), "2024-07-14 IMG_1.jpg")
        XCTAssertEqual(name(.insertValue(.date(.modified, format: "yyyyMMdd-HHmm"), at: .end, separator: "_")),
                       "IMG_1_20240714-1832.jpg")
        XCTAssertEqual(name(.insertValue(.date(.exifTaken, format: "yyyy"), at: .start, separator: "-")), "2020-IMG_1.jpg")
        XCTAssertEqual(name(.insertValue(.date(.now, format: "yyyy"), at: .afterText("IMG"), separator: "")), "IMG1970_1.jpg")
    }

    func testAMissingValueLeavesTheNameWithAWarning() {
        let proposal = run(.insertValue(.date(.exifTaken, format: "yyyy"), at: .start, separator: " "), on: "/x/notes.txt")
        XCTAssertEqual(proposal.newName, "notes.txt")
        XCTAssertEqual(proposal.warnings, ["No EXIF date for “notes.txt”."])
    }

    func testInsertFolderNames() {
        XCTAssertEqual(name(.insertValue(.folders(levels: 1, separator: "-"), at: .start, separator: " ")), "Day 1 IMG_1.jpg")
        XCTAssertEqual(name(.insertValue(.folders(levels: 2, separator: "-"), at: .start, separator: "_")), "Trip-Day 1_IMG_1.jpg")
        XCTAssertEqual(name(.insertValue(.folders(levels: 5, separator: "/"), at: .end, separator: " "), on: "/a/b/c.txt"),
                       "c a/b.txt", "no more folders than there are; a slash is left for validation to refuse")
    }

    /// Folder names come out as stored (NFC here), not as URL decomposes them, like the {parent} token.
    func testFolderNamesKeepTheirStoredForm() {
        let nfdPath = "/Users/me/Ka\u{308}rt/A\u{30A}re/img.jpg"
        let item = FileItemFixtures.item(nfdPath, parentName: "\u{C5}re")
        let pipeline = Pipeline(steps: [RenameStep(kind: .insertValue(.folders(levels: 2, separator: "-"), at: .start, separator: " "))])
        let result = PipelineEngine.apply(pipeline, to: [item], context: context())[0].newName
        XCTAssertEqual(Array(result.unicodeScalars), Array("K\u{E4}rt-\u{C5}re img.jpg".unicodeScalars))
    }

    /// Damaged settings never crash the preview: values out of range are kept within the limits.
    func testOutOfRangeValuesAreClamped() {
        XCTAssertEqual(name(.insertValue(.random(.digits, length: -1), at: .end, separator: "_")).count, "IMG_1_0.jpg".count)
        XCTAssertEqual(name(.insertValue(.random(.digits, length: 1_000_000_000), at: .end, separator: "")).count,
                       "IMG_1.jpg".count + StepLimits.randomLength.upperBound)
        XCTAssertEqual(name(.insertValue(.folders(levels: -3, separator: "-"), at: .start, separator: " ")), "Day 1 IMG_1.jpg")
    }

    /// Nothing to insert (a file at the top of a volume has no folder) leaves the name, with a warning.
    func testAnEmptyValueAddsNoSeparator() {
        let proposal = run(.insertValue(.folders(levels: 1, separator: "-"), at: .start, separator: " - "), on: "/file.txt")
        XCTAssertEqual(proposal.newName, "file.txt")
        XCTAssertEqual(proposal.warnings, ["No folder name for “file.txt”."])
    }

    func testSeparatorsFaceTheText() {
        let value = InsertValue.insert
        XCTAssertEqual(value("X", "_", .index(99), "abc"), "abc_X", "past the end is the end")
        XCTAssertEqual(value("X", "_", .index(1), "abc"), "aX_bc")
        XCTAssertEqual(value("X", "_", .afterText("q"), ""), "", "no anchor in empty text")
        XCTAssertEqual(value("X", "_", .beforeText("q"), "abc"), "abc")
        XCTAssertEqual(value("X", "_", .start, ""), "X")
    }

    func testInsertRandomValues() {
        let digits = name(.insertValue(.random(.digits, length: 6), at: .end, separator: "_"))
        XCTAssertTrue(digits.wholeMatch(of: /IMG_1_\d{6}\.jpg/) != nil, digits)
        XCTAssertEqual(digits, name(.insertValue(.random(.digits, length: 6), at: .end, separator: "_")), "stable for a seed")
        XCTAssertNotEqual(digits, name(.insertValue(.random(.digits, length: 6), at: .end, separator: "_"), seed: 2))
        let letters = name(.insertValue(.random(.letters, length: 8), at: .start, separator: ""))
        XCTAssertTrue(letters.wholeMatch(of: /[a-z]{8}IMG_1\.jpg/) != nil, letters)
        let mixed = name(.insertValue(.random(.alphanumeric, length: 12), at: .start, separator: ""))
        XCTAssertTrue(mixed.wholeMatch(of: /[a-z0-9]{12}IMG_1\.jpg/) != nil, mixed)
    }

    func testInsertGUIDs() {
        let full = name(.insertValue(.guid(short: false, uppercase: false), at: .start, separator: ""), on: "/x/.txt")
        XCTAssertTrue(full.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.txt/) != nil, full)
        let short = name(.insertValue(.guid(short: true, uppercase: true), at: .end, separator: "-"))
        XCTAssertTrue(short.wholeMatch(of: /IMG_1-[0-9A-F]{8}\.jpg/) != nil, short)
    }

    func testInsertFileInfo() {
        XCTAssertEqual(name(.insertValue(.info(.size), at: .end, separator: " "), size: 3_200_000), "IMG_1 3.2 MB.jpg")
        XCTAssertEqual(name(.insertValue(.info(.dimensions), at: .end, separator: "_")), "IMG_1_4032x3024.jpg")
        XCTAssertEqual(name(.insertValue(.info(.cameraModel), at: .start, separator: " ")), "EOS R6 IMG_1.jpg")
        XCTAssertEqual(name(.insertValue(.info(.kind), at: .start, separator: " ")), "Image IMG_1.jpg")
        XCTAssertEqual(FileSize.text(999), "999 B")
        XCTAssertEqual(FileSize.text(1_500), "1.5 KB")
        XCTAssertEqual(FileSize.text(2_000_000_000), "2 GB")
    }

    // MARK: Other new steps

    func testPadNumbers() {
        XCTAssertEqual(name(.padNumbers(width: 3), on: "/x/track 1 of 12.mp3"), "track 001 of 012.mp3")
        XCTAssertEqual(name(.padNumbers(width: 2), on: "/x/v1234.txt"), "v1234.txt", "never shortened")
    }

    func testRemoveByKind() {
        let path = "/x/Report #3 (final), 2024 🎉+ok.txt"
        XCTAssertEqual(name(.removeKind(.digits), on: path), "Report # (final),  🎉+ok.txt")
        XCTAssertEqual(name(.removeKind(.punctuation), on: path), "Report 3 final 2024 🎉+ok.txt")
        XCTAssertEqual(name(.removeKind(.symbols), on: path), "Report #3 (final), 2024 ok.txt")
        XCTAssertEqual(name(.removeKind(.emoji), on: path), "Report #3 (final), 2024 +ok.txt")
        XCTAssertEqual(name(.removeKind(.whitespace), on: path), "Report#3(final),2024🎉+ok.txt")
        XCTAssertEqual(name(.removeKind(.allButLettersDigitsSpaces), on: path), "Report 3 final 2024 ok.txt")
        XCTAssertEqual(name(.removeKind(.digits), on: "/x/café 2.txt"), "café .txt")
    }

    func testChangeExtensionWhateverTheTarget() {
        XCTAssertEqual(name(.changeExtension(to: "jpeg")), "IMG_1.jpeg")
        XCTAssertEqual(name(.changeExtension(to: ".PNG"), target: .filename), "IMG_1.PNG", "a leading dot is dropped")
        XCTAssertEqual(name(.changeExtension(to: ""), on: "/x/notes.txt"), "notes")
        XCTAssertEqual(name(.changeExtension(to: "md"), on: "/x/no extension"), "no extension.md")
        let folder = FileItemFixtures.item("/x/Folder", isDirectory: true)
        let result = PipelineEngine.apply(Pipeline(steps: [RenameStep(kind: .changeExtension(to: "txt"))]), to: [folder],
                                          context: context())
        XCTAssertEqual(result[0].newName, "Folder", "folders get no extension")
    }

    func testTruncateCountsCharacters() {
        XCTAssertEqual(name(.truncate(length: 3), on: "/x/Räksmörgås.txt"), "Räk.txt")
        XCTAssertEqual(name(.truncate(length: 2), on: "/x/🎉🎉🎉e\u{301}.txt"), "🎉🎉.txt")
        XCTAssertEqual(name(.truncate(length: 50), on: "/x/short.txt"), "short.txt")
    }

    func testTitles() {
        XCTAssertEqual(RenameStep(kind: .insertValue(.date(.created, format: "yyyy"), at: .start, separator: "")).title,
                       "Insert date created (yyyy) at the start")
        XCTAssertEqual(RenameStep(kind: .padNumbers(width: 3)).title, "Pad numbers to 3 digits")
        XCTAssertEqual(RenameStep(kind: .changeExtension(to: "")).title, "Remove the extension")
        XCTAssertEqual(RenameStep(kind: .truncate(length: 40)).title, "Shorten to 40 characters")
    }

    // MARK: Presets

    func testPresetsWithOptionsOutOfRangeAreRefused() {
        let bad: [RenameStep.Kind] = [
            .insertValue(.date(.created, format: "yyyy/MM"), at: .start, separator: ""),
            .insertValue(.date(.created, format: ""), at: .start, separator: ""),
            .insertValue(.folders(levels: 9, separator: ""), at: .start, separator: ""),
            .insertValue(.random(.digits, length: 0), at: .start, separator: ""),
            .insertValue(.random(.digits, length: 33), at: .start, separator: ""),
            .insertValue(.info(.size), at: .index(5_000), separator: ""),
            .padNumbers(width: 11),
            .truncate(length: 0),
            .truncate(length: 256),
        ]
        for kind in bad {
            XCTAssertNotNil(PresetCodec.problem(with: RenameStep(kind: kind)), "\(kind)")
        }
        XCTAssertNil(PresetCodec.problem(with: RenameStep(kind: .insertValue(.guid(short: true, uppercase: false),
                                                                             at: .end, separator: "-"))))
    }

    func testOldSavedStepsStillDecode() throws {
        let saved = #"{"id":"7C9A4D2E-1111-4222-8333-944455556666","isEnabled":true,"target":"name","kind":{"changeCase":{"_0":"title"}}}"#
        let step = try JSONDecoder().decode(RenameStep.self, from: Data(saved.utf8))
        XCTAssertEqual(step.kind, .changeCase(.title))
        let new = RenameStep(kind: .insertValue(.random(.digits, length: 4), at: .end, separator: "_"))
        XCTAssertEqual(try JSONDecoder().decode(RenameStep.self, from: JSONEncoder().encode(new)), new)
    }
}
