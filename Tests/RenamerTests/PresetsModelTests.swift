import XCTest
import FileCore
import RenameEngine
import History
@testable import Renamer

/// Saving, applying, renaming, deleting, importing and exporting rename presets.
@MainActor
final class PresetsModelTests: XCTestCase {
    private var base: URL!
    private var defaults: UserDefaults!
    private var settings: AppSettings!
    private var renamer: RenamerModel!

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-presets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: "renamer-tests-\(UUID().uuidString)"))
        settings = AppSettings(defaults: defaults)
        settings.protectedRules = []
        let files = FileListModel()
        let history = HistoryModel(store: HistoryStore(directory: base.appendingPathComponent("history")), files: files)
        renamer = RenamerModel(files: files, settings: settings, history: history)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: base) }

    private let tidy = [RenameStep(kind: .trim), RenameStep(kind: .changeCase(.lower))]

    func testSavingKeepsTheStepsUnderANameAndSurvivesARestart() throws {
        renamer.pipeline.steps = tidy
        XCTAssertFalse(renamer.isSavedAsPreset)
        let saved = try XCTUnwrap(renamer.savePreset(named: "  Tidy  "))
        XCTAssertEqual(saved.name, "Tidy")
        XCTAssertTrue(renamer.isSavedAsPreset)
        XCTAssertEqual(AppSettings(defaults: defaults).presets.map(\.name), ["Tidy"])
    }

    /// Steps that wouldn't load again (they fail the import checks) are refused with the reason,
    /// instead of being saved and silently dropped at the next launch.
    func testStepsThatWouldNotLoadAgainAreNotSaved() {
        renamer.pipeline.steps = [RenameStep(kind: .trim), RenameStep(kind: .regex(RegexOptions(pattern: "(unclosed")))]
        XCTAssertEqual(renamer.presetProblem?.hasPrefix("Step 2:"), true)
        XCTAssertNil(renamer.savePreset(named: "Broken"))
        XCTAssertEqual(AppSettings(defaults: defaults).presets, [])
        renamer.pipeline.steps = tidy
        XCTAssertNil(renamer.presetProblem)
    }

    func testSavingUnderAnExistingNameReplacesThatPreset() throws {
        renamer.pipeline.steps = tidy
        renamer.savePreset(named: "Tidy")
        renamer.pipeline.steps = [RenameStep(kind: .trim)]
        renamer.savePreset(named: "tidy")
        XCTAssertEqual(renamer.presets.count, 1)
        XCTAssertEqual(renamer.presets.first?.pipeline.steps.map(\.kind), [.trim])
    }

    func testApplyingReplacesTheStepsWithCopies() throws {
        renamer.pipeline.steps = tidy
        let preset = try XCTUnwrap(renamer.savePreset(named: "Tidy"))
        renamer.pipeline.steps = []
        renamer.apply(preset)
        XCTAssertEqual(renamer.pipeline.steps.map(\.kind), tidy.map(\.kind))
        XCTAssertTrue(Set(renamer.pipeline.steps.map(\.id)).isDisjoint(with: preset.pipeline.steps.map(\.id)),
                      "editing the steps never changes the preset")
    }

    func testRenamingAndDeleting() throws {
        renamer.pipeline.steps = tidy
        let preset = try XCTUnwrap(renamer.savePreset(named: "Tidy"))
        renamer.renamePreset(preset.id, to: "Clean up")
        XCTAssertEqual(renamer.presets.map(\.name), ["Clean up"])
        renamer.renamePreset(preset.id, to: "   ")
        XCTAssertEqual(renamer.presets.map(\.name), ["Clean up"], "an empty name is ignored")
        renamer.deletePreset(preset.id)
        XCTAssertTrue(renamer.presets.isEmpty)
        XCTAssertTrue(AppSettings(defaults: defaults).presets.isEmpty)
    }

    func testImportAddsThePresetUnderAFreeName() async throws {
        renamer.pipeline.steps = tidy
        let preset = try XCTUnwrap(renamer.savePreset(named: "Tidy"))
        let url = base.appendingPathComponent("tidy.json")
        try await renamer.exportPreset(preset, to: url)
        let imported = try await renamer.importPreset(from: url)
        XCTAssertEqual(imported.name, "Tidy 2")
        XCTAssertEqual(renamer.presets.map(\.name), ["Tidy", "Tidy 2"])
    }

    func testABadImportChangesNothingAndSaysWhy() async throws {
        let url = base.appendingPathComponent("bad.json")
        try Data("{\"format\":\"renamer-preset\",\"version\":9}".utf8).write(to: url)
        do {
            try await renamer.importPreset(from: url)
            XCTFail("a preset from a newer version is refused")
        } catch {
            XCTAssertEqual(error.message, PresetError.newerVersion.message)
        }
        XCTAssertTrue(renamer.presets.isEmpty)
    }
}
