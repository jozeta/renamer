import XCTest
@testable import RenameEngine

final class TextOperationsTests: XCTestCase {
    private func apply(_ kind: RenameStep.Kind, _ text: String) -> String {
        TextOperations.apply(kind, to: text)
    }

    func testReplaceOccurrences() {
        XCTAssertEqual(apply(.replace(find: "a", with: "x", occurrence: .first, caseSensitive: true), "banana"), "bxnana")
        XCTAssertEqual(apply(.replace(find: "a", with: "x", occurrence: .last, caseSensitive: true), "banana"), "bananx")
        XCTAssertEqual(apply(.replace(find: "a", with: "x", occurrence: .all, caseSensitive: true), "banana"), "bxnxnx")
        XCTAssertEqual(apply(.replace(find: "img_", with: "", occurrence: .all, caseSensitive: false), "IMG_img_1"), "1")
        XCTAssertEqual(apply(.replace(find: "img_", with: "", occurrence: .all, caseSensitive: true), "IMG_img_1"), "IMG_1")
        XCTAssertEqual(apply(.replace(find: "", with: "x", occurrence: .all, caseSensitive: true), "abc"), "abc")
    }

    func testInsert() {
        XCTAssertEqual(apply(.insert(text: "pre_", at: .start), "name"), "pre_name")
        XCTAssertEqual(apply(.insert(text: "_end", at: .end), "name"), "name_end")
        XCTAssertEqual(apply(.insert(text: "-", at: .index(2)), "name"), "na-me")
        XCTAssertEqual(apply(.insert(text: "-", at: .index(99)), "name"), "name-")
        XCTAssertEqual(apply(.insert(text: "X", at: .afterText("_")), "a_b"), "a_Xb")
        XCTAssertEqual(apply(.insert(text: "X", at: .beforeText("_")), "a_b"), "aX_b")
        XCTAssertEqual(apply(.insert(text: "X", at: .afterText("#")), "a_b"), "a_b")
    }

    func testRemove() {
        XCTAssertEqual(apply(.removeText("IMG_", occurrence: .all, caseSensitive: true), "IMG_1"), "1")
        XCTAssertEqual(apply(.removeRange(from: 1, count: 10), "abc"), "a")
        XCTAssertEqual(apply(.removeRange(from: 5, count: 1), "abc"), "abc")
        XCTAssertEqual(apply(.removeFirst(2), "åäö"), "ö")
        XCTAssertEqual(apply(.removeLast(2), "åäö"), "å")
        XCTAssertEqual(apply(.removeLast(9), "åäö"), "")
    }

    func testCaseStyles() {
        let text = "hello wORLD ö"
        XCTAssertEqual(apply(.changeCase(.lower), text), "hello world ö")
        XCTAssertEqual(apply(.changeCase(.upper), text), "HELLO WORLD Ö")
        XCTAssertEqual(apply(.changeCase(.title), text), "Hello World Ö")
        XCTAssertEqual(apply(.changeCase(.sentence), text), "Hello world ö")
        XCTAssertEqual(apply(.changeCase(.toggle), text), "HELLO World Ö")
        XCTAssertEqual(apply(.changeCase(.title), "holiday_in-åre"), "Holiday_In-Åre")
    }

    func testWhitespace() {
        XCTAssertEqual(apply(.trim, "  a b  "), "a b")
        XCTAssertEqual(apply(.normalizeWhitespace, "  a \t b  "), "a b")
    }

    func testCharacters() {
        XCTAssertEqual(apply(.removeDiacritics, "Räksmörgås"), "Raksmorgas")
        XCTAssertEqual(apply(.replaceSpaces(with: "_"), "a b c"), "a_b_c")
        XCTAssertEqual(apply(.replaceCharacters(set: "[]", with: "-"), "a[1]b"), "a-1-b")
    }

    func testUnicodeNormalization() {
        XCTAssertEqual(Array(apply(.unicodeNormalize(.nfc), "a\u{30A}").unicodeScalars), ["\u{E5}"])
        XCTAssertEqual(Array(apply(.unicodeNormalize(.nfd), "\u{E5}").unicodeScalars), ["a", "\u{30A}"])
    }

    func testEveryKindRoundTripsThroughJSON() throws {
        let kinds: [RenameStep.Kind] = [
            .replace(find: "a", with: "b", occurrence: .first, caseSensitive: false),
            .insert(text: "{counter}", at: .afterText("_")), .removeText("x", occurrence: .last, caseSensitive: true),
            .removeRange(from: 1, count: 2), .removeFirst(1), .removeLast(1), .changeCase(.title), .trim,
            .normalizeWhitespace, .removeDiacritics, .replaceSpaces(with: "-"), .replaceCharacters(set: "#", with: ""),
            .unicodeNormalize(.nfc), .template("{name}"),
        ]
        for kind in kinds {
            let step = RenameStep(kind: kind)
            XCTAssertEqual(try JSONDecoder().decode(RenameStep.self, from: JSONEncoder().encode(step)), step)
            XCTAssertFalse(step.title.isEmpty)
        }
    }
}
