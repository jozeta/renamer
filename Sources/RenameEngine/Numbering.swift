import Foundation

public enum NumberPosition: String, Codable, Sendable, CaseIterable {
    case prefix, suffix
}

/// How a number is written.
public enum NumberStyle: String, Codable, Sendable, CaseIterable {
    case decimal
    /// a, b … z, aa, ab … (1 is a).
    case lowerLetters, upperLetters
    /// i, ii, iii … (1 to 3999).
    case lowerRoman, upperRoman
    case lowerHex, upperHex

    public var label: String {
        switch self {
        case .decimal: "1, 2, 3"
        case .lowerLetters: "a, b, c"
        case .upperLetters: "A, B, C"
        case .lowerRoman: "i, ii, iii"
        case .upperRoman: "I, II, III"
        case .lowerHex: "Hex (… 9, a, b)"
        case .upperHex: "Hex (… 9, A, B)"
        }
    }

    /// Whether padding with zeros applies.
    public var isPadded: Bool { self == .decimal || self == .lowerHex || self == .upperHex }
}

/// Settings of a numbering step: `start`, `start + increment`, … written in `style`.
public struct NumberOptions: Codable, Sendable, Equatable {
    public var start = 1
    public var increment = 1
    /// Minimum number of digits: 3 gives 001 (decimal and hex only).
    public var padding = 3
    public var position: NumberPosition = .suffix
    public var separator = "_"
    /// Start again for every folder.
    public var resetPerFolder = false
    public var style: NumberStyle = .decimal
    /// Each number used this many times in a row: 2 gives 1, 1, 2, 2.
    public var repeatEach = 1
    /// After this many numbers, back to `start`; 0 never.
    public var restartAfter = 0

    public init() {}

    /// The number for the item at this 0-based position.
    public func value(at index: Int) -> Int {
        var step = index / max(1, repeatEach)
        if restartAfter > 0 { step %= restartAfter }
        return start + step * increment
    }

    /// The number text for the item at this 0-based position.
    public func text(at index: Int) -> String { render(at: index).text }

    /// The text, and a warning when the style can't write this number (it is written in decimal).
    public func render(at index: Int) -> (text: String, warning: String?) {
        let value = value(at: index)
        switch style {
        case .decimal:
            return (padded(String(abs(value)), negative: value < 0), nil)
        case .lowerHex, .upperHex:
            let digits = String(abs(value), radix: 16, uppercase: style == .upperHex)
            return (padded(digits, negative: value < 0), nil)
        case .lowerLetters, .upperLetters:
            guard value >= 1 else { return (String(value), "Letters start at 1, so \(value) is written as a number.") }
            let letters = Self.letters(value)
            return (style == .upperLetters ? letters.uppercased() : letters, nil)
        case .lowerRoman, .upperRoman:
            guard (1...3_999).contains(value) else {
                return (String(value), "Roman numerals go from 1 to 3999, so \(value) is written as a number.")
            }
            let roman = Self.roman(value)
            return (style == .lowerRoman ? roman.lowercased() : roman, nil)
        }
    }

    private func padded(_ digits: String, negative: Bool) -> String {
        let zeros = style.isPadded ? max(0, padding - digits.count) : 0
        return (negative ? "-" : "") + String(repeating: "0", count: zeros) + digits
    }

    /// Bijective base 26: 1 a, 26 z, 27 aa.
    static func letters(_ value: Int) -> String {
        var remaining = value
        var scalars: [Character] = []
        while remaining > 0 {
            remaining -= 1
            scalars.append(Character(UnicodeScalar(UInt8(97 + remaining % 26))))
            remaining /= 26
        }
        return String(scalars.reversed())
    }

    static func roman(_ value: Int) -> String {
        let table: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
                                      (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var remaining = value
        var result = ""
        for (amount, symbol) in table {
            while remaining >= amount {
                result += symbol
                remaining -= amount
            }
        }
        return result
    }

    /// Keys missing from settings saved by an earlier version keep their defaults.
    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = try container.decode(.start, or: start)
        increment = try container.decode(.increment, or: increment)
        padding = try container.decode(.padding, or: padding)
        position = try container.decode(.position, or: position)
        separator = try container.decode(.separator, or: separator)
        resetPerFolder = try container.decode(.resetPerFolder, or: resetPerFolder)
        style = try container.decode(.style, or: style)
        repeatEach = try container.decode(.repeatEach, or: repeatEach)
        restartAfter = try container.decode(.restartAfter, or: restartAfter)
    }
}

extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` when settings saved by an earlier version don't have it.
    func decode<T: Decodable>(_ key: Key, or fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}
