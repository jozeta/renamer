import XCTest
@testable import RenameEngine

final class CaseStyleTests: XCTestCase {
    private let text = "the lord of the RINGS-in NASA_file2"

    private func apply(_ style: CaseStyle, _ text: String, seed: UInt64 = 1) -> String {
        TextOperations.changeCase(text, style, random: StableRandom(seed: seed))
    }

    func testCodeStylesSplitOnSeparatorsAndCaseChanges() {
        XCTAssertEqual(apply(.camel, text), "theLordOfTheRingsInNasaFile2")
        XCTAssertEqual(apply(.pascal, text), "TheLordOfTheRingsInNasaFile2")
        XCTAssertEqual(apply(.snake, text), "the_lord_of_the_rings_in_nasa_file2")
        XCTAssertEqual(apply(.kebab, text), "the-lord-of-the-rings-in-nasa-file2")
        XCTAssertEqual(apply(.screamingSnake, text), "THE_LORD_OF_THE_RINGS_IN_NASA_FILE2")
        // Existing camel case and acronyms are words too, and letters beyond ASCII stay letters.
        XCTAssertEqual(apply(.snake, "myHTTPServer v2"), "my_http_server_v2")
        XCTAssertEqual(apply(.camel, "åre  örn"), "åreÖrn")
        XCTAssertEqual(apply(.kebab, "--"), "")
    }

    func testSmartTitleKeepsSmallWordsAndAcronyms() {
        XCTAssertEqual(apply(.smartTitle, text), "The Lord of the RINGS-in NASA_File2")
        XCTAssertEqual(apply(.smartTitle, "of mice and men"), "Of Mice and Men", "first and last words are capitalised")
        XCTAssertEqual(apply(.smartTitle, "resa till och från åre"), "Resa till och från Åre", "Swedish small words")
        XCTAssertEqual(apply(.smartTitle, "a"), "A")
        XCTAssertEqual(apply(.smartTitle, "the 2nd album of 3rd party"), "The 2nd Album of 3rd Party")
        XCTAssertEqual(apply(.pascal, "file 2nd"), "File2nd")
    }

    func testFirstLetterChangesOnlyTheFirstLetter() {
        XCTAssertEqual(apply(.firstLetter, text), "The lord of the RINGS-in NASA_file2")
        XCTAssertEqual(apply(.firstLetter, "  2 äpplen"), "  2 Äpplen")
        XCTAssertEqual(apply(.firstLetter, "123"), "123")
    }

    func testRandomCaseIsTheSameForTheSameSeed() {
        let long = String(repeating: "abcdefgh", count: 4) + " 123 -"
        let first = apply(.random, long, seed: 7)
        XCTAssertEqual(first, apply(.random, long, seed: 7))
        XCTAssertNotEqual(first, apply(.random, long, seed: 8))
        XCTAssertEqual(first.lowercased(), long, "only the case of letters changes")
        XCTAssertNotEqual(first, long.lowercased())
        XCTAssertNotEqual(first, long.uppercased())
    }

    func testRandomCaseInAPipelineIsStableAcrossPreviews() throws {
        let item = FileItemFixtures.item("/x/some long name for random case.txt")
        let pipeline = Pipeline(steps: [RenameStep(kind: .changeCase(.random))])
        func name(seed: UInt64) -> String {
            PipelineEngine.apply(pipeline, to: [item], context: RenameContext(seed: seed, imageMetadata: { _ in nil }))[0].newName
        }
        XCTAssertEqual(name(seed: 3), name(seed: 3))
        XCTAssertNotEqual(name(seed: 3), name(seed: 4))
    }

    func testEveryStyleHasALabel() {
        XCTAssertEqual(Set(CaseStyle.allCases.map(\.label)).count, CaseStyle.allCases.count)
        XCTAssertEqual(CaseStyle.camel.label, "camelCase")
    }
}
