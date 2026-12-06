import Foundation
import FileCore

/// Limits a step to some files. Checked against the file as it is on disk (its original name, size
/// and kind), so earlier steps never change which files a step applies to.
public struct StepCondition: Codable, Sendable, Equatable {
    public enum Match: String, Codable, Sendable, CaseIterable {
        /// Every criterion must hold.
        case all
        /// At least one must hold.
        case any
    }

    public static let maxCriteria = 5

    public var match: Match
    /// None: every file matches.
    public var criteria: [Criterion]

    public init(match: Match = .all, criteria: [Criterion] = []) {
        self.match = match
        self.criteria = criteria
    }

    /// Whether the step applies to this item. `regexes` holds the compiled `nameMatches` patterns by
    /// criterion index.
    func matches(_ item: FileItem, regexes: [Int: RegexStep.Prepared]) throws(RegexError) -> Bool {
        guard !criteria.isEmpty else { return true }
        for (index, criterion) in criteria.enumerated() {
            let holds = try criterion.holds(for: item, regex: regexes[index])
            if match == .any && holds { return true }
            if match == .all && !holds { return false }
        }
        return match == .all
    }

    /// The `nameMatches` patterns compiled, by criterion index (case is ignored, as for "contains").
    func prepared() throws(RegexError) -> [Int: RegexStep.Prepared] {
        var prepared: [Int: RegexStep.Prepared] = [:]
        for (index, criterion) in criteria.enumerated() {
            if case let .nameMatches(pattern) = criterion.test, !pattern.isEmpty {
                prepared[index] = try RegexStep.Prepared(RegexOptions(pattern: pattern, caseInsensitive: true))
            }
        }
        return prepared
    }

    /// Why the condition can't be used, with the editor's limits; nil when it can.
    public var problem: String? {
        guard criteria.count <= Self.maxCriteria else { return "a condition can have at most \(Self.maxCriteria) criteria." }
        for criterion in criteria {
            switch criterion.test {
            case let .nameContains(text), let .nameMatches(text):
                guard text.count <= StepLimits.conditionText else { return "the condition's text is too long." }
            case let .extensions(list):
                guard list.joined().count <= StepLimits.conditionText else { return "the condition's text is too long." }
            case let .size(min, max):
                if let min, min < 0 { return "the condition's size is out of range." }
                if let max, max < 0 { return "the condition's size is out of range." }
            case .kind, .isFolder: continue
            }
            if case let .nameMatches(pattern) = criterion.test, !pattern.isEmpty,
               let error = RegexStep.validate(RegexOptions(pattern: pattern, caseInsensitive: true)) {
                return "condition: " + error.message
            }
        }
        return nil
    }

    /// A short summary for the step list.
    public var summary: String {
        let parts = criteria.map(\.summary)
        guard !parts.isEmpty else { return "all files" }
        return parts.joined(separator: match == .all ? " and " : " or ")
    }
}

/// One test of a step condition, optionally negated.
public struct Criterion: Codable, Sendable, Equatable {
    public enum Test: Codable, Sendable, Equatable {
        case kind(FileKind)
        /// Without dots, any case; "tar.gz" matches the end of the name.
        case extensions([String])
        /// The original name contains this text, case ignored.
        case nameContains(String)
        /// The original name matches this regular expression, case ignored.
        case nameMatches(String)
        /// Size in bytes; a nil end is open.
        case size(min: Int64?, max: Int64?)
        case isFolder
    }

    public var test: Test
    public var negated: Bool

    /// The largest size a condition can hold (1 PB): typed values above it are clamped.
    public static let maximumBytes: Int64 = 1_000_000_000_000_000

    /// Bytes for a size typed in MB: negative is 0, too large is `maximumBytes`, NaN is no limit.
    public static func bytes(megabytes: Double) -> Int64? {
        guard !megabytes.isNaN else { return nil }
        let bytes = max(0, megabytes) * 1_000_000
        return bytes >= Double(maximumBytes) ? maximumBytes : Int64(bytes)
    }

    public init(test: Test, negated: Bool = false) {
        self.test = test
        self.negated = negated
    }

    func holds(for item: FileItem, regex: RegexStep.Prepared?) throws(RegexError) -> Bool {
        let result: Bool
        switch test {
        case let .kind(kind):
            result = FileKind.of(item) == kind
        case let .extensions(list):
            let name = item.name.lowercased()
            result = !item.isDirectory && list.contains { raw in
                let ext = raw.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
                return !ext.isEmpty && name.hasSuffix("." + ext)
            }
        case let .nameContains(text):
            result = !text.isEmpty && item.name.localizedCaseInsensitiveContains(text)
        case .nameMatches:
            result = try regex?.matches(item.name) ?? false
        case let .size(min, max):
            result = !item.isDirectory && (min.map { item.size >= $0 } ?? true) && (max.map { item.size <= $0 } ?? true)
        case .isFolder:
            result = item.isDirectory
        }
        return negated ? !result : result
    }

    var summary: String {
        let text: String = switch test {
        case let .kind(kind): "\(negated ? "not " : "")\(kind.label.lowercased())"
        case let .extensions(list): "\(negated ? "not " : "")." + list.joined(separator: ", .")
        case let .nameContains(text): "name \(negated ? "without" : "with") “\(text)”"
        case let .nameMatches(pattern): "name \(negated ? "not " : "")matching “\(pattern)”"
        case let .size(min, max):
            (negated ? "not " : "") + [min.map { "≥ \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" },
                                       max.map { "≤ \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" }]
                .compactMap { $0 }.joined(separator: " and ")
        case .isFolder: negated ? "files" : "folders"
        }
        return text
    }
}
