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
    /// A search on one name ran over `RegexStep.budget` and was stopped: the pattern backtracks
    /// without end on names like that one.
    case tooSlow
    /// The search was stopped because its task was cancelled (a newer preview replaces it).
    case cancelled

    public var message: String {
        switch self {
        case let .invalidPattern(reason): "The regular expression is not valid: \(reason)"
        case let .unknownGroup(group): "No group “\(group)” could be found. If the expression has one, use its number instead, such as $2."
        case .tooSlow: "The regular expression takes too long and was stopped. Make it simpler, for example "
            + "without a repeat inside a repeat such as (\\w+)*."
        case .cancelled: "Cancelled"
        }
    }
}

/// Regex replace and extract. Replacements are expanded here (not by NSRegularExpression's template
/// syntax) so `$1`, `${name}`, `\$` and `\\` behave the same everywhere and can be validated up front.
public enum RegexStep {
    /// How long one search on one name may take. Real patterns take microseconds; one that
    /// backtracks without end (from a shared preset, say) would otherwise hang the preview.
    static let budget: Duration = .milliseconds(250)

    public static func validate(_ options: RegexOptions) -> RegexError? {
        do throws(RegexError) {
            _ = try Prepared(options)
            return nil
        } catch {
            return error
        }
    }

    static func replace(_ text: String, _ options: RegexOptions) throws(RegexError) -> String {
        try Prepared(options).replace(text)
    }

    /// Keeps only the first match (or the chosen group of it). No match leaves the text unchanged.
    static func extract(_ text: String, _ options: RegexOptions) throws(RegexError) -> String {
        try Prepared(options).extract(text)
    }

    /// A step's expression, replacement and group, compiled once and used for every file.
    struct Prepared {
        private let options: RegexOptions
        private let compiled: Compiled
        private let template: RegexTemplate
        private let group: Int

        init(_ options: RegexOptions) throws(RegexError) {
            self.options = options
            let compiled = try Compiled(options)
            self.compiled = compiled
            template = try compiled.template(options.replacement)
            group = try options.group.map { group throws(RegexError) in try compiled.groupIndex(group) } ?? 0
        }

        func replace(_ text: String) throws(RegexError) -> String {
            var matches = try compiled.matches(in: text)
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

        /// Whether the expression matches anywhere in the text.
        func matches(_ text: String) throws(RegexError) -> Bool {
            try !compiled.matches(in: text).isEmpty
        }

        func extract(_ text: String) throws(RegexError) -> String {
            guard let match = try compiled.matches(in: text).first else { return text }
            let range = match.range(at: group)
            guard range.location != NSNotFound else { return "" }
            return (text as NSString).substring(with: range)
        }
    }

    // MARK: Compiled expression

    private struct Compiled {
        let regex: NSRegularExpression
        /// Each capturing group's name (nil when unnamed); group n is at index n − 1.
        let groups: [String?]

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
            groups = Self.capturingGroups(in: options.pattern)
        }

        /// Every match, or `.tooSlow` when the search runs over the budget (`.cancelled` when its task is). `.reportProgress` makes ICU
        /// call back during a long search, so a runaway one is stopped, not just noticed afterwards.
        func matches(in text: String) throws(RegexError) -> [NSTextCheckingResult] {
            let clock = ContinuousClock()
            let deadline = clock.now + RegexStep.budget
            var found: [NSTextCheckingResult] = []
            var stopped: RegexError?
            regex.enumerateMatches(in: text, options: [.reportProgress],
                                   range: NSRange(location: 0, length: (text as NSString).length)) { match, _, stop in
                if let match { found.append(match) }
                if Task.isCancelled {
                    stopped = .cancelled
                } else if clock.now > deadline {
                    stopped = .tooSlow
                }
                if stopped != nil { stop.pointee = true }
            }
            if let stopped { throw stopped }
            return found
        }

        /// A group by number ("2") or name ("year"), as an index into a match.
        func groupIndex(_ group: String) throws(RegexError) -> Int {
            if let number = Int(group) {
                guard (0...regex.numberOfCaptureGroups).contains(number) else { throw .unknownGroup(group) }
                return number
            }
            // If this reading of the pattern disagrees with the regex (comments under (?x), say), the
            // names can't be trusted, so refuse rather than pick the wrong group.
            guard groups.count == regex.numberOfCaptureGroups,
                  let index = groups.firstIndex(of: group), index < regex.numberOfCaptureGroups else {
                throw .unknownGroup(group)
            }
            return index + 1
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

        /// Every capturing group in order: its name, or nil when it is unnamed. Skips escaped
        /// characters, character classes and non-capturing groups, so names and numbers always agree.
        private static func capturingGroups(in pattern: String) -> [String?] {
            var result: [String?] = []
            let characters = Array(pattern)
            var index = 0
            var classDepth = 0 // ICU sets nest: [[a-z](]
            while index < characters.count {
                let character = characters[index]
                if character == "\\" {
                    // \Q…\E is quoted text: nothing in it is a group.
                    if index + 1 < characters.count, characters[index + 1] == "Q" {
                        index += 2
                        while index < characters.count,
                              !(characters[index] == "\\" && index + 1 < characters.count && characters[index + 1] == "E") {
                            index += 1
                        }
                    }
                    index += 2
                    continue
                }
                if character == "[" { classDepth += 1 } else if character == "]" && classDepth > 0 { classDepth -= 1 }
                if character == "(" && classDepth == 0 {
                    if index + 1 < characters.count && characters[index + 1] == "?" {
                        // (?<name>…) captures; (?:…), (?=…), (?<=…), (?<!…) and flags don't.
                        if index + 3 < characters.count, characters[index + 2] == "<",
                           characters[index + 3] != "=", characters[index + 3] != "!" {
                            let rest = characters[(index + 3)...]
                            result.append(rest.firstIndex(of: ">").map { String(characters[(index + 3)..<$0]) })
                        }
                    } else {
                        result.append(nil)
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
