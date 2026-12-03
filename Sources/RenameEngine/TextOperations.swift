import Foundation

/// The steps that need nothing but the text itself. Tokens, regex and numbering live elsewhere.
enum TextOperations {
    static func apply(_ kind: RenameStep.Kind, to text: String) -> String {
        switch kind {
        case let .replace(find, with, occurrence, caseSensitive):
            return replace(find, with: with, in: text, occurrence: occurrence, caseSensitive: caseSensitive)
        case let .insert(insertion, position):
            return insert(insertion, at: position, in: text)
        case let .removeText(find, occurrence, caseSensitive):
            return replace(find, with: "", in: text, occurrence: occurrence, caseSensitive: caseSensitive)
        case let .removeRange(from, count):
            guard from >= 0, count > 0, from < text.count else { return text }
            let start = text.index(text.startIndex, offsetBy: from)
            let end = text.index(start, offsetBy: min(count, text.distance(from: start, to: text.endIndex)))
            return String(text[..<start] + text[end...])
        case let .removeFirst(count):
            return String(text.dropFirst(max(0, count)))
        case let .removeLast(count):
            return String(text.dropLast(max(0, count)))
        case let .changeCase(style):
            return changeCase(text, style)
        case .trim:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .normalizeWhitespace:
            return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .removeDiacritics:
            return text.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        case let .replaceSpaces(with):
            return text.replacingOccurrences(of: " ", with: with)
        case let .replaceCharacters(set, with):
            let characters = Set(set)
            return text.map { characters.contains($0) ? with : String($0) }.joined()
        case let .unicodeNormalize(form):
            return form == .nfc ? text.precomposedStringWithCanonicalMapping : text.decomposedStringWithCanonicalMapping
        case .regex, .regexExtract, .number, .template:
            return text
        }
    }

    private static func replace(_ find: String, with replacement: String, in text: String,
                                occurrence: Occurrence, caseSensitive: Bool) -> String {
        guard !find.isEmpty else { return text }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        switch occurrence {
        case .all:
            return text.replacingOccurrences(of: find, with: replacement, options: options)
        case .first:
            guard let range = text.range(of: find, options: options) else { return text }
            return text.replacingCharacters(in: range, with: replacement)
        case .last:
            guard let range = text.range(of: find, options: options.union(.backwards)) else { return text }
            return text.replacingCharacters(in: range, with: replacement)
        }
    }

    private static func insert(_ insertion: String, at position: InsertPosition, in text: String) -> String {
        switch position {
        case .start:
            return insertion + text
        case .end:
            return text + insertion
        case let .index(index):
            let offset = min(max(0, index), text.count)
            var result = text
            result.insert(contentsOf: insertion, at: text.index(text.startIndex, offsetBy: offset))
            return result
        case let .afterText(anchor):
            guard !anchor.isEmpty, let range = text.range(of: anchor) else { return text }
            return text.replacingCharacters(in: range.upperBound..<range.upperBound, with: insertion)
        case let .beforeText(anchor):
            guard !anchor.isEmpty, let range = text.range(of: anchor) else { return text }
            return text.replacingCharacters(in: range.lowerBound..<range.lowerBound, with: insertion)
        }
    }

    private static func changeCase(_ text: String, _ style: CaseStyle) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        switch style {
        case .lower:
            return text.lowercased(with: locale)
        case .upper:
            return text.uppercased(with: locale)
        case .title:
            // A word starts after anything that isn't a letter or digit, so "_in-åre" → "_In-Åre".
            var result = ""
            var atWordStart = true
            for character in text {
                let piece = String(character)
                result += atWordStart ? piece.uppercased(with: locale) : piece.lowercased(with: locale)
                atWordStart = !(character.isLetter || character.isNumber)
            }
            return result
        case .sentence:
            let lowered = text.lowercased(with: locale)
            guard let first = lowered.firstIndex(where: \.isLetter) else { return lowered }
            return lowered.replacingCharacters(in: first...first, with: String(lowered[first]).uppercased(with: locale))
        case .toggle:
            return text.map { character in
                let piece = String(character)
                return character.isUppercase ? piece.lowercased(with: locale) : piece.uppercased(with: locale)
            }.joined()
        }
    }
}
