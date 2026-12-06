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
        struct Example {
            let pattern: String, replacement: String, before: String, after: String
        }
        let examples = [
            Example(pattern: #"^(\d{4})(\d{2})(\d{2}) "#, replacement: "$1-$2-$3_", before: "20240621 Beach", after: "2024-06-21_Beach"),
            Example(pattern: #"(?<show>.+)\.S(?<s>\d+)E(?<e>\d+).*"#, replacement: "${show} ${s}x${e}",
                    before: "Show.S01E02.1080p", after: "Show 01x02"),
            Example(pattern: #"\s*\(\d+\)$"#, replacement: "", before: "report (2)", after: "report"),
            Example(pattern: #"^(.+), (.+)$"#, replacement: "$2 $1", before: "Smith, Anna", after: "Anna Smith"),
        ]
        for example in examples {
            let options = RegexOptions(pattern: example.pattern, replacement: example.replacement)
            XCTAssertEqual(try RegexStep.replace(example.before, options), example.after, example.pattern)
        }
    }

    /// Review finding: group names and numbers must come from the same reading of the pattern.
    func testNamedGroupsAfterACharacterClassOrAnEscapedBackslash() throws {
        let inClass = RegexOptions(pattern: #"[(?<a>x)](?<b>y)"#, replacement: "${b}")
        XCTAssertNil(RegexStep.validate(inClass))
        XCTAssertEqual(try RegexStep.replace("ay", inClass), "y")
        XCTAssertEqual(RegexStep.validate(RegexOptions(pattern: #"[(?<a>x)](?<b>y)"#, replacement: "${a}")), .unknownGroup("a"))
        let afterBackslash = RegexOptions(pattern: #"\\(?<a>.)"#, replacement: "${a}")
        XCTAssertNil(RegexStep.validate(afterBackslash))
        XCTAssertEqual(try RegexStep.replace(#"\q"#, afterBackslash), "q")
    }

    /// Review finding: quoted text and nested sets don't count as groups, and a pattern the reading
    /// can't follow refuses names instead of picking the wrong group.
    func testNamedGroupsAfterQuotingNestedSetsAndComments() throws {
        let quoted = RegexOptions(pattern: #"\Q(\E(?<a>x)(?<b>y)"#, replacement: "${a}")
        XCTAssertNil(RegexStep.validate(quoted))
        XCTAssertEqual(try RegexStep.replace("(xy", quoted), "x")
        let nested = RegexOptions(pattern: #"[[a-c](](?<a>x)(?<b>y)"#, replacement: "${b}")
        XCTAssertNil(RegexStep.validate(nested))
        XCTAssertEqual(try RegexStep.replace("(xy", nested), "y")
        // A ( in a comment: the reading disagrees with the regex, so the name is refused.
        let commented = RegexOptions(pattern: "(?x) (?<a>x) # (\n (?<b>y)", replacement: "${b}")
        XCTAssertEqual(RegexStep.validate(commented), .unknownGroup("b"))
        // Numbers still work there.
        XCTAssertNil(RegexStep.validate(RegexOptions(pattern: "(?x) (?<a>x) # (\n (?<b>y)", replacement: "$2")))
    }

    /// A search stopped because its task was cancelled says so; it isn't a pattern that is too slow.
    func testACancelledSearchIsNotCalledTooSlow() async {
        let options = RegexOptions(pattern: #"^(\w+\s?)*$"#, replacement: "x")
        let work = Task.detached { () -> RegexError? in
            do throws(RegexError) {
                _ = try RegexStep.replace(String(repeating: "a", count: 40) + "-", options)
                return nil
            } catch {
                return error
            }
        }
        work.cancel()
        let error = await work.value
        XCTAssertEqual(error, .cancelled)
    }
}
