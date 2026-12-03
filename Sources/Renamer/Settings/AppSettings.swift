import Foundation
import Observation
import FileCore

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

    /// Built once per change of the rules (it resolves every rule's path), not on every lookup.
    private(set) var protectedPaths: ProtectedPaths

    private enum Keys {
        static let scanOptions = "scanOptions"
        static let extensionPolicy = "extensionPolicy"
        static let protectedRules = "protectedRules"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        scanOptions = Self.load(ScanOptions.self, from: defaults, key: Keys.scanOptions) ?? ScanOptions()
        extensionPolicy = defaults.string(forKey: Keys.extensionPolicy).flatMap(ExtensionPolicy.init) ?? .lastWithCompound
        let rules = Self.load([PathRule].self, from: defaults, key: Keys.protectedRules) ?? ProtectedPaths.defaultRules()
        protectedRules = rules
        protectedPaths = ProtectedPaths(rules: rules)
    }

    func resetToDefaults() {
        scanOptions = ScanOptions()
        extensionPolicy = .lastWithCompound
        protectedRules = ProtectedPaths.defaultRules()
    }

    private func save<Value: Encodable>(_ value: Value, as key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    /// A stored value that no longer decodes (an older format) falls back to the default.
    private static func load<Value: Decodable>(_ type: Value.Type, from defaults: UserDefaults, key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
