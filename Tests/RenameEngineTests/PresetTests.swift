import XCTest
@testable import RenameEngine

/// Presets are shared as files, so an imported one is untrusted: everything is checked first.
final class PresetTests: XCTestCase {
    private func preset(_ steps: [RenameStep] = [RenameStep(kind: .trim), RenameStep(kind: .changeCase(.lower))],
                        name: String = "Tidy names") -> RenamePreset {
        RenamePreset(name: name, pipeline: Pipeline(steps: steps, sort: .created, ascending: false))
    }

    /// The encoded preset as a JSON object, to tamper with.
    private func json(_ preset: RenamePreset) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: PresetCodec.encode(preset)) as? [String: Any])
    }

    private func data(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

    private func refusal(_ data: Data, file: StaticString = #filePath, line: UInt = #line) -> PresetError? {
        do {
            _ = try PresetCodec.decode(data)
            XCTFail("accepted", file: file, line: line)
            return nil
        } catch {
            return error
        }
    }

    func testAPresetRoundTripsWithNewIDs() throws {
        let original = preset()
        let loaded = try PresetCodec.decode(PresetCodec.encode(original))
        XCTAssertEqual(loaded.name, "Tidy names")
        XCTAssertEqual(loaded.pipeline.steps.map(\.kind), original.pipeline.steps.map(\.kind))
        XCTAssertEqual(loaded.pipeline.sort, .created)
        XCTAssertFalse(loaded.pipeline.ascending)
        XCTAssertNotEqual(loaded.id, original.id)
        XCTAssertTrue(Set(loaded.pipeline.steps.map(\.id)).isDisjoint(with: original.pipeline.steps.map(\.id)))
    }

    func testTheFileSaysWhatItIs() throws {
        let object = try json(preset())
        XCTAssertEqual(object["format"] as? String, "renamer-preset")
        XCTAssertEqual(object["version"] as? Int, 1)
    }

    func testExtraKeysAreIgnored() throws {
        var object = try json(preset())
        object["comment"] = "made on another Mac"
        XCTAssertEqual(try PresetCodec.decode(data(object)).name, "Tidy names")
    }

    func testAnOversizedFileIsRefusedBeforeItIsRead() {
        XCTAssertEqual(refusal(Data(count: PresetCodec.maximumSize + 1)), .tooLarge)
    }

    func testDeeplyNestedJSONIsRefusedWithoutCrashing() {
        let nested = Data((String(repeating: "[", count: 400_000) + String(repeating: "]", count: 400_000)).utf8)
        XCTAssertEqual(refusal(nested), .notAPreset)
        let inside = "{\"format\":\"renamer-preset\",\"version\":1,\"x\":" + String(repeating: "[", count: 200_000)
            + String(repeating: "]", count: 200_000) + "}"
        XCTAssertNotNil(refusal(Data(inside.utf8)))
    }

    func testSomethingElseIsRefused() throws {
        XCTAssertEqual(refusal(Data("not json".utf8)), .notAPreset)
        XCTAssertEqual(refusal(try data(["format": "something-else", "version": 1])), .notAPreset)
    }

    func testANewerVersionIsRefused() throws {
        var object = try json(preset())
        object["version"] = 2
        XCTAssertEqual(refusal(try data(object)), .newerVersion)
        XCTAssertEqual(PresetError.newerVersion.message, "This preset was made by a newer version of renamer.")
    }

    func testTooManyStepsAreRefused() throws {
        let steps = (0...PresetCodec.maximumSteps).map { _ in RenameStep(kind: .trim) }
        XCTAssertEqual(refusal(PresetCodec.encode(preset(steps))), .tooManySteps)
    }

    func testAnOverlongTextIsRefused() throws {
        let long = String(repeating: "x", count: PresetCodec.maximumText + 1)
        let step = RenameStep(kind: .replace(find: long, with: "", occurrence: .all, caseSensitive: false))
        XCTAssertEqual(refusal(PresetCodec.encode(preset([step]))), .textTooLong)
    }

    func testANameIsNeeded() throws {
        XCTAssertEqual(refusal(PresetCodec.encode(preset(name: "   "))), .badName)
        XCTAssertEqual(refusal(PresetCodec.encode(preset(name: String(repeating: "n", count: 101)))), .badName)
    }

    func testAnInvalidRegexIsRefusedWithItsStep() throws {
        let options = RegexOptions(pattern: "(unclosed")
        let refused = refusal(PresetCodec.encode(preset([RenameStep(kind: .trim), RenameStep(kind: .regex(options))])))
        guard case let .badStep(number, message) = refused else { return XCTFail("\(String(describing: refused))") }
        XCTAssertEqual(number, 2)
        XCTAssertTrue(message.contains("regular expression"))
        XCTAssertTrue(refused?.message.hasPrefix("Step 2: ") ?? false)
    }

    func testNumbersOutsideTheEditorsRangesAreRefused() throws {
        var options = NumberOptions()
        options.padding = 500
        guard case .badStep(1, _) = refusal(PresetCodec.encode(preset([RenameStep(kind: .number(options))]))) else {
            return XCTFail("padding 500 accepted")
        }
        guard case .badStep(1, _) = refusal(PresetCodec.encode(preset([RenameStep(kind: .removeFirst(-3))]))) else {
            return XCTFail("a negative count accepted")
        }
        for change in [{ (options: inout NumberOptions) in options.repeatEach = 0 },
                       { (options: inout NumberOptions) in options.restartAfter = -1 }] {
            var options = NumberOptions()
            change(&options)
            guard case .badStep(1, _) = refusal(PresetCodec.encode(preset([RenameStep(kind: .number(options))]))) else {
                return XCTFail("repeat or restart out of range accepted")
            }
        }
    }
}
