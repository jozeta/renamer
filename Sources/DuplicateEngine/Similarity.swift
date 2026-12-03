import Foundation

/// Name similarity measures, each from 0 (nothing alike) to 1 (the same). They compare characters
/// (grapheme clusters), so "å" is one character.
public enum Similarity {
    /// 1 − edit distance ÷ the longer length.
    public static func levenshtein(_ lhs: String, _ rhs: String) -> Double {
        let left = Array(lhs), right = Array(rhs)
        let longest = max(left.count, right.count)
        guard longest > 0 else { return 1 }
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        var previous = Array(0...right.count)
        var current = Array(repeating: 0, count: right.count + 1)
        for (row, leftChar) in left.enumerated() {
            current[0] = row + 1
            for (column, rightChar) in right.enumerated() {
                let substitution = previous[column] + (leftChar == rightChar ? 0 : 1)
                current[column + 1] = min(substitution, previous[column + 1] + 1, current[column] + 1)
            }
            swap(&previous, &current)
        }
        return 1 - Double(previous[right.count]) / Double(longest)
    }

    /// Jaro-Winkler: favours names that share their beginning (prefix scale 0.1, up to 4 characters).
    public static func jaroWinkler(_ lhs: String, _ rhs: String) -> Double {
        let left = Array(lhs), right = Array(rhs)
        if left == right { return 1 }
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let range = max(0, max(left.count, right.count) / 2 - 1)
        var leftMatched = Array(repeating: false, count: left.count)
        var rightMatched = Array(repeating: false, count: right.count)
        var matches = 0
        for index in left.indices {
            let low = max(0, index - range), high = min(right.count - 1, index + range)
            guard low <= high else { continue }
            for other in low...high where !rightMatched[other] && left[index] == right[other] {
                leftMatched[index] = true
                rightMatched[other] = true
                matches += 1
                break
            }
        }
        guard matches > 0 else { return 0 }
        var transpositions = 0
        var other = 0
        for index in left.indices where leftMatched[index] {
            while !rightMatched[other] { other += 1 }
            if left[index] != right[other] { transpositions += 1 }
            other += 1
        }
        let count = Double(matches)
        let jaro = (count / Double(left.count) + count / Double(right.count)
                    + (count - Double(transpositions) / 2) / count) / 3
        let prefix = zip(left, right).prefix(4).prefix { $0 == $1 }.count
        return jaro + Double(prefix) * 0.1 * (1 - jaro)
    }

    /// Shared words ÷ all words (words split on spaces).
    public static func tokenJaccard(_ lhs: String, _ rhs: String) -> Double {
        let left = Set(lhs.split(separator: " ")), right = Set(rhs.split(separator: " "))
        let union = left.union(right)
        guard !union.isEmpty else { return 1 }
        return Double(left.intersection(right).count) / Double(union.count)
    }
}
