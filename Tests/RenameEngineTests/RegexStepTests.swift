import XCTest
@testable import RenameEngine

final class RegexStepTests: XCTestCase {
    func testCaptureGroupsInReplacement() throws {
        let options = RegexOptions(pattern: #"IMG_(\d{4})(\d{2})(\d{2})_.*"#, replacement: "$1-$2-$3")
        XCTAssertEqual(try RegexStep.replace("IMG_20240621_1405", options), "2024-06-21")
    }

    func testNamedGroups() throws {
        let options = RegexOptions(pattern: #"(?<y>\d{4})-(?<m>\d{2})"#, replacement: "${m}.${y}")
        XCTAssertEqual(try RegexStep.replace("report 2024-06", options), "report 06.2024")
    }

    func testGreedyAndLazy() throws {
        XCTAssertEqual(try RegexStep.replace("a1b2b", RegexOptions(pattern: "a.*b", replacement: "X", occurrence: .first)), "X")
        XCTAssertEqual(try RegexStep.replace("a1b2b", RegexOptions(pattern: "a.*?b", replacement: "X", occurrence: .first)), "X2b")
    }

    func testCaseInsensitiveAndOccurrence() throws {
        XCTAssertEqual(try RegexStep.replace("IMG_img_", RegexOptions(pattern: "img_", replacement: "", caseInsensitive: true)), "")
        XCTAssertEqual(try RegexStep.replace("a1a2", RegexOptions(pattern: #"\d"#, replacement: "#", occurrence: .first)), "a#a2")
        XCTAssertEqual(try RegexStep.replace("a1a2", RegexOptions(pattern: #"\d"#, replacement: "#", occurrence: .last)), "a1a#")
    }

    func testLiteralDollarIsEscaped() throws {
        XCTAssertEqual(try RegexStep.replace("price", RegexOptions(pattern: "price", replacement: #"\$5"#)), "$5")
    }

    func testExtract() throws {
        let text = "Holiday 2024-06-21 beach"
        XCTAssertEqual(try RegexStep.extract(text, RegexOptions(pattern: #"\d{4}-\d{2}-\d{2}"#)), "2024-06-21")
        XCTAssertEqual(try RegexStep.extract(text, RegexOptions(pattern: #"(\d{4})-(\d{2})"#, group: "2")), "06")
        XCTAssertEqual(try RegexStep.extract(text, RegexOptions(pattern: #"(?<year>\d{4})"#, group: "year")), "2024")
        XCTAssertEqual(try RegexStep.extract(text, RegexOptions(pattern: "nomatch")), text)
    }

    func testInvalidPatternIsReported() {
        let error = RegexStep.validate(RegexOptions(pattern: "(["))
        guard case .invalidPattern(let message) = error else { return XCTFail("got \(String(describing: error))") }
        XCTAssertFalse(message.isEmpty)
        XCTAssertThrowsError(try RegexStep.replace("abc", RegexOptions(pattern: "([")))
    }

    func testUnknownGroupIsReported() {
        XCTAssertEqual(RegexStep.validate(RegexOptions(pattern: "(?<a>x)", replacement: "${nope}")), .unknownGroup("nope"))
        XCTAssertEqual(RegexStep.validate(RegexOptions(pattern: "(x)", replacement: "$3")), .unknownGroup("3"))
        XCTAssertEqual(RegexStep.validate(RegexOptions(pattern: "(x)", group: "2")), .unknownGroup("2"))
        XCTAssertNil(RegexStep.validate(RegexOptions(pattern: "(x)", replacement: "$1")))
    }

    func testMessagesAreReadable() {
        XCTAssertTrue(RegexError.unknownGroup("y").message.contains("y"))
    }

    /// The examples in the README must do what the README says.
    func testReadmeExamples() throws {
        let examples: [(String, String, String, String)] = [
            (#"^(\d{4})(\d{2})(\d{2}) "#, "$1-$2-$3_", "20240621 Beach", "2024-06-21_Beach"),
            (#"(?<show>.+)\.S(?<s>\d+)E(?<e>\d+).*"#, "${show} ${s}x${e}", "Show.S01E02.1080p", "Show 01x02"),
            (#"\s*\(\d+\)$"#, "", "report (2)", "report"),
            (#"^(.+), (.+)$"#, "$2 $1", "Smith, Anna", "Anna Smith"),
        ]
        for (pattern, replacement, before, after) in examples {
            XCTAssertEqual(try RegexStep.replace(before, RegexOptions(pattern: pattern, replacement: replacement)), after, pattern)
        }
    }
}
