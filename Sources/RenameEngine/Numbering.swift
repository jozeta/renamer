import Foundation

public enum NumberPosition: String, Codable, Sendable, CaseIterable {
    case prefix, suffix
}

/// Settings of a numbering step: `start`, `start + increment`, … padded with zeros.
public struct NumberOptions: Codable, Sendable, Equatable {
    public var start = 1
    public var increment = 1
    /// Minimum number of digits: 3 gives 001.
    public var padding = 3
    public var position: NumberPosition = .suffix
    public var separator = "_"
    /// Start again for every folder.
    public var resetPerFolder = false

    public init() {}

    /// The number text for the item at this 0-based position.
    public func text(at index: Int) -> String {
        let value = start + index * increment
        let digits = String(abs(value))
        let padded = String(repeating: "0", count: max(0, padding - digits.count)) + digits
        return value < 0 ? "-" + padded : padded
    }
}
