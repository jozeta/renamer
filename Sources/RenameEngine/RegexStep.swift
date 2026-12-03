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

public enum RegexError: Error, Equatable, Sendable {
    case invalidPattern(String)
    case unknownGroup(String)

    public var message: String {
        switch self {
        case let .invalidPattern(reason): "The regular expression is not valid: \(reason)"
        case let .unknownGroup(group): "The expression has no group “\(group)”."
        }
    }
}

/// Regex replace and extract. Replacements are expanded here (not by NSRegularExpression's template
/// syntax) so `$1`, `${name}`, `\$` and `\\` behave the same everywhere and can be validated up front.
public enum RegexStep {
    public static func validate(_ options: RegexOptions) -> RegexError? {
        do throws(RegexError) {
            let compiled = try Compiled(options)
            _ = try compiled.template(options.replacement)
            if let group = options.group { _ = try compiled.groupIndex(group) }
            return nil
        } catch {
            return error
        }
    }

    static func replace(_ text: String, _ options: RegexOptions) throws(RegexError) -> String {
        let compiled = try Compiled(options)
        let template = try compiled.template(options.replacement)
        var matches = compiled.matches(in: text)
        switch options.occurrence {
        case .all: break
        case .first: matches = Array(matches.prefix(1))
        case .last: matches = Array(matches.suffix(1))
        }
        let source = text as NSString
        var result = text as NSString
        // Replace from the end so earlier ranges stay valid.
        for match in matches.reversed() {
            let replacement = template.expand(match, in: source)
            result = result.replacingCharacters(in: match.range, with: replacement) as NSString
        }
        return result as String
    }

    /// Keeps only the first match (or the chosen group of it). No match leaves the text unchanged.
    static func extract(_ text: String, _ options: RegexOptions) throws(RegexError) -> String {
        let compiled = try Compiled(options)
        let group = try options.group.map { group throws(RegexError) in try compiled.groupIndex(group) } ?? 0
        guard let match = compiled.matches(in: text).first else { return text }
        let range = match.range(at: group)
        guard range.location != NSNotFound else { return "" }
        return (text as NSString).substring(with: range)
    }

    // MARK: Compiled expression

    private struct Compiled {
        let regex: NSRegularExpression
        let names: [String]

        init(_ options: RegexOptions) throws(RegexError) {
            var flags: NSRegularExpression.Options = []
            if options.caseInsensitive { flags.insert(.caseInsensitive) }
            if options.multiline { flags.insert(.anchorsMatchLines) }
            if options.dotMatchesNewlines { flags.insert(.dotMatchesLineSeparators) }
            guard !options.pattern.isEmpty else { throw .invalidPattern("the pattern is empty") }
            do {
                regex = try NSRegularExpression(pattern: options.pattern, options: flags)
            } catch {
                throw .invalidPattern(Self.reason(for: error))
            }
            names = Self.groupNames(in: options.pattern)
        }

        func matches(in text: String) -> [NSTextCheckingResult] {
            regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        }

        /// A group by number ("2") or name ("year"), as an index into a match.
        func groupIndex(_ group: String) throws(RegexError) -> Int {
            if let number = Int(group) {
                guard (0...regex.numberOfCaptureGroups).contains(number) else { throw .unknownGroup(group) }
                return number
            }
            guard let index = names.firstIndex(of: group) else { throw .unknownGroup(group) }
            return namedGroupNumbers[index]
        }

        func template(_ replacement: String) throws(RegexError) -> RegexTemplate {
            var parts: [RegexTemplate.Part] = []
            var literal = ""
            var characters = Array(replacement)[...]
            while let character = characters.popFirst() {
                if character == "\\", let next = characters.popFirst() {
                    literal.append(next)
                } else if character == "$", characters.first == "{" {
                    characters.removeFirst()
                    guard let close = characters.firstIndex(of: "}") else { throw .unknownGroup(String(characters)) }
                    let name = String(characters[..<close])
                    characters = characters[characters.index(after: close)...]
                    parts.append(.literal(literal)); literal = ""
                    parts.append(.group(try groupIndex(name)))
                } else if character == "$", let digit = characters.first, digit.isNumber {
                    var number = ""
                    while let next = characters.first, next.isNumber { number.append(next); characters.removeFirst() }
                    parts.append(.literal(literal)); literal = ""
                    parts.append(.group(try groupIndex(number)))
                } else {
                    literal.append(character)
                }
            }
            parts.append(.literal(literal))
            return RegexTemplate(parts: parts)
        }

        /// Group numbers of the named groups, in the order the names appear.
        private var namedGroupNumbers: [Int] {
            Self.openingGroups(in: regex.pattern).enumerated().compactMap { $0.element ? $0.offset + 1 : nil }
        }

        private static func groupNames(in pattern: String) -> [String] {
            guard let finder = try? NSRegularExpression(pattern: #"(?<!\\)\(\?<([A-Za-z][A-Za-z0-9]*)>"#) else { return [] }
            return finder.matches(in: pattern, range: NSRange(location: 0, length: (pattern as NSString).length))
                .map { (pattern as NSString).substring(with: $0.range(at: 1)) }
        }

        /// For each capturing group in order: true when it is named. Skips escaped and non-capturing parens.
        private static func openingGroups(in pattern: String) -> [Bool] {
            var result: [Bool] = []
            let characters = Array(pattern)
            var index = 0
            var inClass = false
            while index < characters.count {
                let character = characters[index]
                if character == "\\" { index += 2; continue }
                if character == "[" { inClass = true } else if character == "]" { inClass = false }
                if character == "(" && !inClass {
                    if index + 1 < characters.count && characters[index + 1] == "?" {
                        // (?<name>…) captures; (?:…), (?=…), (?<=…), (?<!…) and flags don't.
                        if index + 2 < characters.count && characters[index + 2] == "<",
                           index + 3 < characters.count, characters[index + 3] != "=", characters[index + 3] != "!" {
                            result.append(true)
                        }
                    } else {
                        result.append(false)
                    }
                }
                index += 1
            }
            return result
        }

        private static func reason(for error: Error) -> String {
            let text = (error as NSError).userInfo["NSInvalidValue"].map { "“\($0)”" } ?? ""
            return text.isEmpty ? "check brackets, parentheses and escapes" : "\(text) — check brackets, parentheses and escapes"
        }
    }

}

/// A parsed replacement: literal text and group references.
struct RegexTemplate {
    enum Part { case literal(String), group(Int) }
        let parts: [Part]

        func expand(_ match: NSTextCheckingResult, in source: NSString) -> String {
            parts.map { part in
                switch part {
                case .literal(let text): return text
                case .group(let index):
                    let range = match.range(at: index)
                    return range.location == NSNotFound ? "" : source.substring(with: range)
                }
            }.joined()
        }
}
