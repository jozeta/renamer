import Foundation
import Observation
import FileCore
import RenameEngine
import DuplicateEngine

/// The user's settings, saved in UserDefaults. Complex values are stored as JSON.
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var scanOptions: ScanOptions { didSet { save(scanOptions, as: Keys.scanOptions) } }
    var extensionPolicy: ExtensionPolicy { didSet { defaults.set(extensionPolicy.rawValue, forKey: Keys.extensionPolicy) } }
    var protectedRules: [PathRule] {
        didSet {
            save(protectedRules, as: Keys.protectedRules)
            protectedPaths = ProtectedPaths(rules: protectedRules)
        }
    }

    // Renamer
    /// Digits for numbering and `{counter}` when a step doesn't set its own.
    var numberPadding: Int { didSet { defaults.set(numberPadding, forKey: Keys.numberPadding) } }
    /// Date format for tokens without their own, e.g. `{created}`.
    var dateFormat: String { didSet { defaults.set(dateFormat, forKey: Keys.dateFormat) } }
    /// Numbering order for a new pipeline.
    var defaultSort: SortKey { didSet { defaults.set(defaultSort.rawValue, forKey: Keys.defaultSort) } }
    /// Finished operations older than this are removed from History at launch; failed renames (and
    /// their undos) and unfinished ones are kept.
    var historyRetentionDays: Int { didSet { defaults.set(historyRetentionDays, forKey: Keys.historyRetentionDays) } }
    /// The pipeline as the user last left it.
    var pipeline: Pipeline? { didSet { save(pipeline, as: Keys.pipeline) } }
    /// Saved pipelines. User data, not a setting: Reset to Defaults keeps them.
    var presets: [RenamePreset] { didSet { save(presets, as: Keys.presets) } }
    /// How the duplicate finder compares files, and its scoring weights.
    var duplicateOptions: DuplicateScanOptions { didSet { save(duplicateOptions, as: Keys.duplicateOptions) } }
    /// Which file of a duplicate group to keep, rule by rule.
    var selectionRules: [SelectionRule] { didSet { save(selectionRules, as: Keys.selectionRules) } }
    static let defaultSelectionRules: [SelectionRule] = [.keepOldest]

    static let defaultNumberPadding = 3
    static let defaultDateFormat = "yyyy-MM-dd"
    static let defaultHistoryRetentionDays = 90

    /// Built once per change of the rules (it resolves every rule's path), not on every lookup.
    private(set) var protectedPaths: ProtectedPaths

    private enum Keys {
        static let scanOptions = "scanOptions"
        static let extensionPolicy = "extensionPolicy"
        static let protectedRules = "protectedRules"
        static let numberPadding = "numberPadding"
        static let dateFormat = "dateFormat"
        static let defaultSort = "defaultSort"
        static let historyRetentionDays = "historyRetentionDays"
        static let pipeline = "pipeline"
        static let presets = "presets"
        static let duplicateOptions = "duplicateOptions"
        static let selectionRules = "selectionRules"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        scanOptions = Self.load(ScanOptions.self, from: defaults, key: Keys.scanOptions) ?? ScanOptions()
        extensionPolicy = defaults.string(forKey: Keys.extensionPolicy).flatMap(ExtensionPolicy.init) ?? .lastWithCompound
        let rules = Self.load([PathRule].self, from: defaults, key: Keys.protectedRules) ?? ProtectedPaths.defaultRules()
        protectedRules = rules
        protectedPaths = ProtectedPaths(rules: rules)
        let padding = defaults.object(forKey: Keys.numberPadding) as? Int
        numberPadding = padding.map { min(max($0, 1), 10) } ?? Self.defaultNumberPadding
        let format = defaults.string(forKey: Keys.dateFormat) ?? ""
        dateFormat = Self.isValidDateFormat(format) ? format : Self.defaultDateFormat
        defaultSort = defaults.string(forKey: Keys.defaultSort).flatMap(SortKey.init) ?? .naturalName
        let days = defaults.object(forKey: Keys.historyRetentionDays) as? Int
        historyRetentionDays = days.map { max($0, 1) } ?? Self.defaultHistoryRetentionDays
        pipeline = Self.load(Pipeline.self, from: defaults, key: Keys.pipeline)?.withUniqueIDs()
        // Checked like an imported file: one that fails the checks is left out.
        presets = (Self.load([RenamePreset].self, from: defaults, key: Keys.presets) ?? []).filter { PresetCodec.problem(in: $0) == nil }
        duplicateOptions = (Self.load(DuplicateScanOptions.self, from: defaults, key: Keys.duplicateOptions)
            ?? DuplicateScanOptions()).clamped()
        let keepRules = (Self.load([SelectionRule].self, from: defaults, key: Keys.selectionRules) ?? []).filter(\.isUsable)
        selectionRules = keepRules.isEmpty ? Self.defaultSelectionRules : keepRules
    }

    /// A date format that can go in a filename: not empty, no "/" or ":" (the same rule as templates).
    static func isValidDateFormat(_ format: String) -> Bool {
        (try? Template(parsing: "{date:\(format)}")) != nil
    }

    func resetToDefaults() {
        scanOptions = ScanOptions()
        extensionPolicy = .lastWithCompound
        protectedRules = ProtectedPaths.defaultRules()
        numberPadding = Self.defaultNumberPadding
        dateFormat = Self.defaultDateFormat
        defaultSort = .naturalName
        historyRetentionDays = Self.defaultHistoryRetentionDays
        duplicateOptions = DuplicateScanOptions()
        selectionRules = Self.defaultSelectionRules
    }

    private func save<Value: Encodable>(_ value: Value, as key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    /// A stored value that no longer decodes (an older format) falls back to the default.
    private static func load<Value: Decodable>(_ type: Value.Type, from defaults: UserDefaults, key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

extension SelectionRule {
    /// A stored rule that can decide something: folder rules need a folder, pattern rules a pattern.
    var isUsable: Bool {
        switch self {
        case .keepInFolders(let folders): !folders.filter { !$0.isEmpty }.isEmpty
        case .keepMatching(let pattern): !pattern.isEmpty
        default: true
        }
    }
}
