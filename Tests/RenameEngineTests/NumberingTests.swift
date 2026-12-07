import XCTest
import FileCore
@testable import RenameEngine

final class NumberingTests: XCTestCase {
    private func options(_ style: NumberStyle, start: Int = 1, increment: Int = 1, padding: Int = 1) -> NumberOptions {
        var options = NumberOptions()
        options.style = style
        options.start = start
        options.increment = increment
        options.padding = padding
        return options
    }

    /// The text for this value (index = value - 1 with start 1).
    private func text(_ style: NumberStyle, _ value: Int, padding: Int = 1) -> String {
        options(style, start: value, padding: padding).render(at: 0).text
    }

    func testLetters() {
        XCTAssertEqual([1, 26, 27, 28, 702, 703].map { text(.lowerLetters, $0) }, ["a", "z", "aa", "ab", "zz", "aaa"])
        XCTAssertEqual(text(.upperLetters, 3), "C")
    }

    func testRoman() {
        XCTAssertEqual(text(.lowerRoman, 4), "iv")
        XCTAssertEqual(text(.upperRoman, 1994), "MCMXCIV")
    }

    func testHex() {
        XCTAssertEqual(text(.lowerHex, 255), "ff")
        XCTAssertEqual(text(.upperHex, 255, padding: 4), "00FF")
        XCTAssertEqual(text(.lowerHex, -1), "-1")
    }

    func testOutOfRangeFallsBackToDecimalWithAWarning() {
        let letters = options(.lowerLetters, start: 0).render(at: 0)
        XCTAssertEqual(letters.text, "0")
        XCTAssertNotNil(letters.warning)
        let roman = options(.upperRoman, start: 4000).render(at: 0)
        XCTAssertEqual(roman.text, "4000")
        XCTAssertNotNil(roman.warning)
        XCTAssertNil(options(.decimal, start: -3).render(at: 0).warning)
    }

    func testRepeatAndRestart() {
        var repeating = NumberOptions()
        repeating.repeatEach = 2
        XCTAssertEqual((0..<4).map { repeating.value(at: $0) }, [1, 1, 2, 2])
        var restarting = NumberOptions()
        restarting.restartAfter = 3
        XCTAssertEqual((0..<5).map { restarting.value(at: $0) }, [1, 2, 3, 1, 2])
        var both = NumberOptions()
        both.start = 5
        both.increment = 2
        both.repeatEach = 2
        both.restartAfter = 2
        XCTAssertEqual((0..<6).map { both.value(at: $0) }, [5, 5, 7, 7, 5, 5])
    }

    func testOlderSettingsDecodeWithDefaults() throws {
        let json = #"{"start":1,"increment":1,"padding":3,"position":"suffix","separator":"_","resetPerFolder":false}"#
        let decoded = try JSONDecoder().decode(NumberOptions.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.style, .decimal)
        XCTAssertEqual(decoded.repeatEach, 1)
        XCTAssertEqual(decoded.restartAfter, 0)
        XCTAssertEqual(decoded.padding, 3)
    }

    func testLettersInAPipeline() {
        let files = ["/f/x1.txt", "/f/x2.txt", "/f/x3.txt"].map { FileItemFixtures.item($0) }
        var number = NumberOptions()
        number.style = .lowerLetters
        let pipeline = Pipeline(steps: [RenameStep(kind: .template("x")), RenameStep(kind: .number(number))])
        let names = PipelineEngine.apply(pipeline, to: files, context: RenameContext()).map(\.newName)
        XCTAssertEqual(names, ["x_a.txt", "x_b.txt", "x_c.txt"])
    }
}

final class RenumberTests: XCTestCase {
    private func renumber(_ text: String, block: Int, amount: Int) -> (text: String, warning: String?) {
        Renumber.apply(RenumberOptions(block: block, amount: amount), to: text)
    }

    func testAddsToTheChosenBlockAndKeepsPadding() {
        XCTAssertEqual(renumber("IMG_0012", block: 1, amount: 100).text, "IMG_0112")
        XCTAssertEqual(renumber("a1b2", block: 2, amount: 9).text, "a1b11")
        XCTAssertEqual(renumber("v2_017", block: 0, amount: 1).text, "v2_018")
        XCTAssertEqual(renumber("0999", block: 1, amount: 1).text, "1000")
    }

    func testBelowZeroLeavesTheNameWithAWarning() {
        let result = renumber("x_009", block: 0, amount: -10)
        XCTAssertEqual(result.text, "x_009")
        XCTAssertNotNil(result.warning)
    }

    func testMissingBlockLeavesTheName() {
        XCTAssertEqual(renumber("no digits", block: 1, amount: 5).text, "no digits")
        XCTAssertNil(renumber("no digits", block: 1, amount: 5).warning)
        XCTAssertEqual(renumber("a1b2", block: 3, amount: 5).text, "a1b2")
    }

    func testInAPipelineAndInPresets() {
        let item = FileItemFixtures.item("/f/IMG_0012.jpg")
        let step = RenameStep(kind: .renumber(RenumberOptions(block: 1, amount: 100)))
        XCTAssertEqual(PipelineEngine.apply(Pipeline(steps: [step]), to: [item], context: RenameContext())[0].newName,
                       "IMG_0112.jpg")
        XCTAssertNotNil(PresetCodec.problem(with: RenameStep(kind: .renumber(RenumberOptions(block: 7, amount: 1)))))
        XCTAssertNotNil(PresetCodec.problem(with: RenameStep(kind: .renumber(RenumberOptions(block: 1, amount: 2_000_000)))))
        XCTAssertNil(PresetCodec.problem(with: step))
    }

    func testExtremeAmountsNeverTrap() {
        XCTAssertEqual(renumber("IMG_12", block: 0, amount: Int.min).text, "IMG_12")
        XCTAssertNotNil(renumber("IMG_12", block: 0, amount: Int.min).warning)
        XCTAssertNotNil(renumber("IMG_12", block: 0, amount: Int.max).warning)
        let step = RenameStep(kind: .renumber(RenumberOptions(amount: Int.min)))
        XCTAssertTrue(step.title.hasPrefix("Subtract"))
        XCTAssertNotNil(PresetCodec.problem(with: step), "out of the editor's range")
    }

    func testAmountOutsideTheRangeStopsThePreview() {
        let pipeline = Pipeline(steps: [RenameStep(kind: .renumber(RenumberOptions(amount: 5_000_000)))])
        let proposals = PipelineEngine.apply(pipeline, to: [FileItemFixtures.item("/f/IMG_1.jpg")], context: RenameContext())
        guard case .error = proposals[0].status else { return XCTFail("an amount out of range was accepted") }
    }

    func testABadPositionSaysSo() {
        let pipeline = Pipeline(steps: [RenameStep(kind: .renumber(RenumberOptions(block: 9, amount: 5)))])
        let proposals = PipelineEngine.apply(pipeline, to: [FileItemFixtures.item("/f/IMG_1.jpg")], context: RenameContext())
        guard case let .error(message) = proposals[0].status else { return XCTFail("a bad position was accepted") }
        XCTAssertTrue(message.contains("position"), message)
    }
}
