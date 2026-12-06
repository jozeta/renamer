import Foundation

/// Which part of the filename a step changes.
public enum StepTarget: String, Codable, Sendable, CaseIterable {
    /// The name without its extension (the default).
    case name
    /// Only the extension.
    case ext
    /// The whole filename, extension included.
    case filename
}

public enum CaseStyle: String, Codable, Sendable, CaseIterable {
    case lower, upper, title, sentence, toggle
    /// Title case with small words ("of", "the", "och") lower and all-caps words ("NASA") kept.
    case smartTitle
    /// Only the first letter upper case; the rest as it is.
    case firstLetter
    case camel, pascal, snake, kebab, screamingSnake
    /// Each letter upper or lower at random (stable for the session's seed).
    case random
}

public enum Occurrence: String, Codable, Sendable, CaseIterable {
    case first, last, all
}

public enum UnicodeForm: String, Codable, Sendable, CaseIterable {
    /// Composed: "å" is one character. What Windows and Linux expect.
    case nfc
    /// Decomposed: "å" is "a" plus a ring.
    case nfd
}

public enum InsertPosition: Codable, Sendable, Equatable {
    case start
    case end
    /// Before the character at this 0-based position; past the end means at the end.
    case index(Int)
    case afterText(String)
    case beforeText(String)
}

/// One configurable step of a rename pipeline.
public struct RenameStep: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: Codable, Sendable, Equatable {
        case replace(find: String, with: String, occurrence: Occurrence, caseSensitive: Bool)
        /// `text` is a template, so it can hold tokens such as `{counter}`.
        case insert(text: String, at: InsertPosition)
        case removeText(String, occurrence: Occurrence, caseSensitive: Bool)
        case removeRange(from: Int, count: Int)
        case removeFirst(Int)
        case removeLast(Int)
        case changeCase(CaseStyle)
        case trim
        case normalizeWhitespace
        case removeDiacritics
        case replaceSpaces(with: String)
        case replaceCharacters(set: String, with: String)
        case unicodeNormalize(UnicodeForm)
        case regex(RegexOptions)
        case regexExtract(RegexOptions)
        case number(NumberOptions)
        /// Replaces the target with a template, e.g. `{created:yyyy-MM-dd}_{name}`.
        case template(String)
        /// Inserts a date, folder names, a random value, a GUID or a file detail; `separator` goes
        /// between the value and the text.
        case insertValue(InsertValue, at: InsertPosition, separator: String)
        /// Every run of digits padded with zeros to `width` (never shortened).
        case padNumbers(width: Int)
        case removeKind(CharacterKind)
        /// Sets the extension whatever the step's target; empty removes it. Folders are left alone.
        case changeExtension(to: String)
        /// Keeps the first `length` characters of the target.
        case truncate(length: Int)
        /// Adds to (or subtracts from) a number already in the name.
        case renumber(RenumberOptions)
    }

    public var id: UUID
    public var isEnabled: Bool
    public var target: StepTarget
    public var kind: Kind
    /// Limits the step to some files; nil applies it to every file.
    public var condition: StepCondition?

    public init(id: UUID = UUID(), isEnabled: Bool = true, target: StepTarget = .name, kind: Kind,
                condition: StepCondition? = nil) {
        self.id = id
        self.isEnabled = isEnabled
        self.target = target
        self.kind = kind
        self.condition = condition
    }

    /// A short summary for the pipeline list.
    public var title: String {
        switch kind {
        case let .replace(find, with, occurrence, _):
            "Replace \(occurrence == .all ? "" : "\(occurrence.rawValue) ")“\(find)” with “\(with)”"
        case let .insert(text, position): "Insert “\(text)” \(position.summary)"
        case let .removeText(text, occurrence, _): "Remove \(occurrence == .all ? "" : "\(occurrence.rawValue) ")“\(text)”"
        case let .removeRange(from, count): "Remove \(count) characters from position \(from + 1)"
        case let .removeFirst(count): "Remove first \(count) characters"
        case let .removeLast(count): "Remove last \(count) characters"
        case let .changeCase(style): "Change case to \(style.label)"
        case .trim: "Trim spaces at both ends"
        case .normalizeWhitespace: "Collapse repeated spaces"
        case .removeDiacritics: "Remove accents (å → a)"
        case let .replaceSpaces(with): "Replace spaces with “\(with)”"
        case let .replaceCharacters(set, with): "Replace any of “\(set)” with “\(with)”"
        case let .unicodeNormalize(form): "Normalize Unicode (\(form.rawValue.uppercased()))"
        case let .regex(options): "Regex “\(options.pattern)” → “\(options.replacement)”"
        case let .regexExtract(options): "Keep regex match “\(options.pattern)”"
        case let .number(options): "Number from \(options.start), step \(options.increment)"
        case let .template(template): "Template “\(template)”"
        case let .insertValue(value, position, _): "Insert \(value.summary) \(position.summary)"
        case let .padNumbers(width): "Pad numbers to \(width) digits"
        case let .removeKind(kind):
            kind == .allButLettersDigitsSpaces ? "Keep only letters, digits and spaces" : "Remove \(kind.label)"
        case let .changeExtension(ext): ext.isEmpty ? "Remove the extension" : "Change extension to “\(ext)”"
        case let .truncate(length): "Shorten to \(length) characters"
        case let .renumber(options):
            "\(options.amount < 0 ? "Subtract \(options.amount.magnitude) from" : "Add \(options.amount) to") "
                + (options.block == 0 ? "the last number" : "number \(options.block)")
        }
    }
}

public extension CaseStyle {
    var label: String {
        switch self {
        case .lower: "lowercase"
        case .upper: "UPPERCASE"
        case .title: "Title Case"
        case .sentence: "Sentence case"
        case .toggle: "tOGGLE cASE"
        case .smartTitle: "Smart Title Case"
        case .firstLetter: "First letter capital"
        case .camel: "camelCase"
        case .pascal: "PascalCase"
        case .snake: "snake_case"
        case .kebab: "kebab-case"
        case .screamingSnake: "SCREAMING_SNAKE_CASE"
        case .random: "rAnDoM cAsE"
        }
    }
}

extension InsertPosition {
    var summary: String {
        switch self {
        case .start: "at the start"
        case .end: "at the end"
        case let .index(index): "at position \(index + 1)"
        case let .afterText(text): "after “\(text)”"
        case let .beforeText(text): "before “\(text)”"
        }
    }
}

/// The ranges the step editor offers, and the only values a saved or imported preset may hold.
public enum StepLimits {
    /// A character position, counted from 0.
    public static let position = 0...1_000
    /// A number of characters to remove.
    public static let length = 1...1_000
    public static let start = -1_000_000...1_000_000
    public static let increment = -1_000...1_000
    public static let padding = 1...10
    /// Times each number is used (Number step).
    public static let repeatEach = 1...1_000
    /// Numbers before starting again; 0 never.
    public static let restartAfter = 0...100_000
    /// Which run of digits Renumber changes: 1–6 from the start, 0 the last.
    public static let renumberBlock = 0...6
    public static let renumberAmount = -1_000_000...1_000_000
    /// Characters in a condition's text, pattern or extension list.
    public static let conditionText = 1_000
    /// Folder names the Insert Folder step can use.
    public static let folderLevels = 1...5
    public static let randomLength = 1...32
    public static let truncate = 1...255
    /// Characters in a date format (Insert Date).
    public static let dateFormatLength = 1...64
}
