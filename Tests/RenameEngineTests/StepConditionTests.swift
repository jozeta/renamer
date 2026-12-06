import XCTest
import FileCore
@testable import RenameEngine

final class StepConditionTests: XCTestCase {
    private func names(_ steps: [RenameStep], _ paths: [String], sizes: [Int64]? = nil,
                       folders: Set<String> = []) -> [String] {
        let items = paths.enumerated().map { index, path in
            FileItemFixtures.item(path, size: sizes?[index] ?? 1, isDirectory: folders.contains(path))
        }
        return PipelineEngine.apply(Pipeline(steps: steps), to: items, context: RenameContext()).map(\.newName)
    }

    private func upper(when tests: [Criterion.Test], match: StepCondition.Match = .all, negated: Bool = false) -> RenameStep {
        RenameStep(kind: .changeCase(.upper),
                   condition: StepCondition(match: match, criteria: tests.map { Criterion(test: $0, negated: negated) }))
    }

    func testKind() {
        XCTAssertEqual(names([upper(when: [.kind(.image)])], ["/f/a.jpg", "/f/b.txt"]), ["A.jpg", "b.txt"])
    }

    func testNegatedExtension() {
        XCTAssertEqual(names([upper(when: [.extensions(["txt"])], negated: true)], ["/f/a.jpg", "/f/b.TXT"]), ["A.jpg", "b.TXT"])
    }

    func testAnyOfTwoExtensions() {
        let step = upper(when: [.extensions(["jpg"]), .extensions([".png"])], match: .any)
        XCTAssertEqual(names([step], ["/f/a.jpg", "/f/b.png", "/f/c.gif"]), ["A.jpg", "B.png", "c.gif"])
    }

    func testCompoundExtension() {
        XCTAssertEqual(names([upper(when: [.extensions(["tar.gz"])])], ["/f/a.tar.gz", "/f/b.gz"]), ["A.tar.gz", "b.gz"])
    }

    func testSizeRange() {
        let step = upper(when: [.size(min: 10, max: nil)])
        XCTAssertEqual(names([step], ["/f/a.txt", "/f/b.txt"], sizes: [5, 10]), ["a.txt", "B.txt"])
        let bounded = upper(when: [.size(min: nil, max: 5)])
        XCTAssertEqual(names([bounded], ["/f/a.txt", "/f/b.txt"], sizes: [5, 10]), ["A.txt", "b.txt"])
    }

    func testFolder() {
        XCTAssertEqual(names([upper(when: [.isFolder])], ["/f/dir", "/f/b.txt"], folders: ["/f/dir"]), ["DIR", "b.txt"])
    }

    func testNameContainsIgnoresCase() {
        XCTAssertEqual(names([upper(when: [.nameContains("IMG")])], ["/f/img_1.jpg", "/f/b.jpg"]), ["IMG_1.jpg", "b.jpg"])
    }

    func testNameMatchesRegex() {
        XCTAssertEqual(names([upper(when: [.nameMatches("^\\d+")])], ["/f/12a.jpg", "/f/b12.jpg"]), ["12A.jpg", "b12.jpg"])
    }

    func testAllNeedsEveryCriterion() {
        let step = upper(when: [.kind(.image), .nameContains("a")])
        XCTAssertEqual(names([step], ["/f/a.jpg", "/f/b.jpg", "/f/a.txt"]), ["A.jpg", "b.jpg", "a.txt"])
    }

    func testEmptyConditionMatchesEverything() {
        let step = RenameStep(kind: .changeCase(.upper), condition: StepCondition(match: .all, criteria: []))
        XCTAssertEqual(names([step], ["/f/a.jpg"]), ["A.jpg"])
    }

    /// Earlier steps don't change which files a step applies to.
    func testConditionUsesTheOriginalName() {
        let rename = RenameStep(kind: .template("photo"))
        XCTAssertEqual(names([rename, upper(when: [.nameContains("a")])], ["/f/a.jpg", "/f/b.jpg"]), ["PHOTO.jpg", "photo.jpg"])
    }

    func testNumberingCountsOnlyMatchingFiles() {
        let number = RenameStep(kind: .number(NumberOptions()),
                                condition: StepCondition(match: .all, criteria: [Criterion(test: .kind(.image))]))
        XCTAssertEqual(names([number], ["/f/a.jpg", "/f/b.txt", "/f/c.jpg"]), ["a_001.jpg", "b.txt", "c_002.jpg"])
    }

    func testCounterTokenCountsOnlyMatchingFiles() {
        let insert = RenameStep(kind: .insert(text: "-{counter}", at: .end),
                                condition: StepCondition(match: .all, criteria: [Criterion(test: .kind(.image))]))
        XCTAssertEqual(names([insert], ["/f/a.jpg", "/f/b.txt", "/f/c.jpg"]), ["a-001.jpg", "b.txt", "c-002.jpg"])
    }

    func testBadConditionRegexStopsPreview() {
        let proposals = PipelineEngine.apply(Pipeline(steps: [upper(when: [.nameMatches("(")])]),
                                             to: [FileItemFixtures.item("/f/a.jpg")], context: RenameContext())
        guard case let .error(message) = proposals[0].status else { return XCTFail("a bad regex was accepted") }
        XCTAssertTrue(message.hasPrefix("Step 1: "), message)
    }

    func testOlderStepsDecodeWithoutACondition() throws {
        let saved = try JSONEncoder().encode(RenameStep(kind: .trim))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        object.removeValue(forKey: "condition")
        let decoded = try JSONDecoder().decode(RenameStep.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.condition)
    }

    func testPresetsRefuseTooManyCriteriaAndLongPatterns() {
        let six = StepCondition(match: .all, criteria: Array(repeating: Criterion(test: .isFolder), count: 6))
        XCTAssertNotNil(PresetCodec.problem(with: RenameStep(kind: .trim, condition: six)))
        let long = StepCondition(match: .all, criteria: [Criterion(test: .nameMatches(String(repeating: "a", count: 5_000)))])
        XCTAssertNotNil(PresetCodec.problem(with: RenameStep(kind: .trim, condition: long)))
        let fine = StepCondition(match: .any, criteria: [Criterion(test: .kind(.image))])
        XCTAssertNil(PresetCodec.problem(with: RenameStep(kind: .trim, condition: fine)))
    }

    func testSameStepsComparesConditions() {
        let plain = Pipeline(steps: [RenameStep(kind: .trim)])
        let limited = Pipeline(steps: [RenameStep(kind: .trim, condition: StepCondition(match: .all, criteria: []))])
        XCTAssertFalse(plain.hasSameSteps(as: limited))
    }

    func testAnEmptyPatternIsNotYetAProblem() {
        let condition = StepCondition(criteria: [Criterion(test: .nameMatches(""))])
        XCTAssertNil(condition.problem)
        XCTAssertEqual(names([upper(when: [.nameMatches("")])], ["/f/a.jpg"]), ["a.jpg"], "an empty pattern matches nothing")
    }

    func testMegabytesAreClampedToAUsableSize() {
        XCTAssertEqual(Criterion.bytes(megabytes: 1.5), 1_500_000)
        XCTAssertEqual(Criterion.bytes(megabytes: -3), 0)
        XCTAssertEqual(Criterion.bytes(megabytes: 1e13), Criterion.maximumBytes)
        XCTAssertNil(Criterion.bytes(megabytes: .nan))
        XCTAssertEqual(Criterion.bytes(megabytes: .infinity), Criterion.maximumBytes)
    }
}
