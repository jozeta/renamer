import Foundation

/// Settings of a regular-expression step.
public struct RegexOptions: Codable, Sendable, Equatable {
    public var pattern: String
    /// For replace: the replacement, with `$1` or `${name}` for groups.
    public var replacement: String
    public var caseInsensitive = false
    public var multiline = false
    public var dotMatchesNewlines = false
    public var occurrence: Occurrence = .all
    /// For extract: the group to keep (a number or a name); nil keeps the whole match.
    public var group: String?

    public init(pattern: String, replacement: String = "", caseInsensitive: Bool = false,
                occurrence: Occurrence = .all, group: String? = nil) {
        self.pattern = pattern
        self.replacement = replacement
        self.caseInsensitive = caseInsensitive
        self.occurrence = occurrence
        self.group = group
    }
}
