import Foundation

extension TextOperations {
    private static let locale = Locale(identifier: "en_US_POSIX")

    /// Words Smart Title Case keeps lower case unless first or last (English and Swedish).
    static let smallWords: Set<String> = [
        "a", "an", "and", "as", "at", "but", "by", "for", "from", "in", "into", "nor", "of", "on", "or",
        "the", "to", "up", "via", "vs", "with",
        "av", "en", "ett", "från", "för", "i", "med", "och", "om", "på", "till", "vid", "åt",
    ]

    /// `random` decides the letters of `.random`; the other styles ignore it.
    static func changeCase(_ text: String, _ style: CaseStyle, random: StableRandom = StableRandom(seed: 0)) -> String {
        switch style {
        case .lower: return text.lowercased(with: locale)
        case .upper: return text.uppercased(with: locale)
        case .title: return title(text)
        case .sentence:
            let lowered = text.lowercased(with: locale)
            return upperFirstLetter(lowered)
        case .toggle:
            return text.map { character in
                let piece = String(character)
                return character.isUppercase ? piece.lowercased(with: locale) : piece.uppercased(with: locale)
            }.joined()
        case .smartTitle: return smartTitle(text)
        case .firstLetter: return upperFirstLetter(text)
        case .camel:
            let parts = words(text)
            return (parts.first.map { $0.lowercased(with: locale) } ?? "") + parts.dropFirst().map(capitalised).joined()
        case .pascal: return words(text).map(capitalised).joined()
        case .snake: return words(text).map { $0.lowercased(with: locale) }.joined(separator: "_")
        case .kebab: return words(text).map { $0.lowercased(with: locale) }.joined(separator: "-")
        case .screamingSnake: return words(text).map { $0.uppercased(with: locale) }.joined(separator: "_")
        case .random:
            var random = random
            return text.map { character in
                let piece = String(character)
                guard character.isLetter else { return piece }
                return random.next(below: 2) == 0 ? piece.lowercased(with: locale) : piece.uppercased(with: locale)
            }.joined()
        }
    }

    /// A word starts after anything that isn't a letter or digit, so "_in-åre" → "_In-Åre".
    private static func title(_ text: String) -> String {
        var result = ""
        var atWordStart = true
        for character in text {
            let piece = String(character)
            result += atWordStart ? piece.uppercased(with: locale) : piece.lowercased(with: locale)
            atWordStart = !(character.isLetter || character.isNumber)
        }
        return result
    }

    private static func upperFirstLetter(_ text: String) -> String {
        guard let first = text.firstIndex(where: \.isLetter) else { return text }
        return text.replacingCharacters(in: first...first, with: String(text[first]).uppercased(with: locale))
    }

    /// The word in lower case with its first character upper case; "2nd" stays "2nd".
    private static func capitalised(_ word: String) -> String {
        let lowered = word.lowercased(with: locale)
        guard let first = lowered.first, first.isLetter else { return lowered }
        return String(first).uppercased(with: locale) + lowered.dropFirst()
    }

    /// Title case word by word, keeping separators: small words lower (not first or last), words in
    /// capitals of two letters or more kept ("NASA").
    private static func smartTitle(_ text: String) -> String {
        var runs: [(text: String, isWord: Bool)] = []
        for character in text {
            let isWord = character.isLetter || character.isNumber
            if let last = runs.last, last.isWord == isWord {
                runs[runs.count - 1].text.append(character)
            } else {
                runs.append((String(character), isWord))
            }
        }
        let wordIndices = runs.indices.filter { runs[$0].isWord }
        for (position, index) in wordIndices.enumerated() {
            let word = runs[index].text
            let isEdge = position == 0 || position == wordIndices.count - 1
            if word.count >= 2, word.allSatisfy({ !$0.isLetter || $0.isUppercase }), word.contains(where: \.isLetter) {
                continue
            }
            let lowered = word.lowercased(with: locale)
            runs[index].text = !isEdge && smallWords.contains(lowered) ? lowered : capitalised(lowered)
        }
        return runs.map(\.text).joined()
    }

    /// The words of a name for code styles: split at anything not a letter or digit, where a lower
    /// case letter or digit meets an upper case one ("myFile"), and before the last capital of a run
    /// that starts a new word ("HTTPServer" → "HTTP", "Server").
    static func words(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { result.append(current) }
                current = ""
                continue
            }
            if let previous = current.last {
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let lowerToUpper = (previous.isLowercase || previous.isNumber) && character.isUppercase
                let endOfAcronym = previous.isUppercase && character.isUppercase && (next?.isLowercase ?? false)
                if lowerToUpper || endOfAcronym {
                    result.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
