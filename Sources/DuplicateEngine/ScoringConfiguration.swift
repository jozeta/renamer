import Foundation

/// Points per signal for likely-related files, and the thresholds. Tuned so that, as in the design:
/// same name + same size ≈ 95, similar name + same size ≈ 85, similar name alone in "possible".
/// The total is capped at 99: only identical content scores 100.
public struct ScoringConfiguration: Codable, Sendable, Equatable {
    /// The same name once copy markers (" (1)", " copy") are removed.
    public var sameName = 60
    /// Names at least `nameThreshold` alike.
    public var similarName = 50
    public var sameSize = 35
    /// Sizes within 10 % of each other.
    public var similarSize = 10
    public var sameType = 5
    /// Modification dates within `dateTolerance`.
    public var sameDates = 10
    /// Images with the same pixel dimensions.
    public var sameImageSize = 10
    /// Images taken at the same moment (and with the same camera, when both say).
    public var sameCapture = 20
    /// Groups scoring less are not shown.
    public var minimumScore = 50
    public var dateTolerance: TimeInterval = 2
    /// 0…1: how alike two names must be to count as similar.
    public var nameThreshold = 0.85
    /// Images whose perceptual hashes differ in at most this many of 64 bits are visually similar.
    public var imageDistance = 8
    /// The score of two visually similar images with identical hashes, before names and details;
    /// each differing bit takes one point off.
    public var visualBase = 92

    public init() {}

    /// Keys missing from settings saved by an earlier version keep their defaults.
    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sameName = try container.decode(.sameName, or: sameName)
        similarName = try container.decode(.similarName, or: similarName)
        sameSize = try container.decode(.sameSize, or: sameSize)
        similarSize = try container.decode(.similarSize, or: similarSize)
        sameType = try container.decode(.sameType, or: sameType)
        sameDates = try container.decode(.sameDates, or: sameDates)
        sameImageSize = try container.decode(.sameImageSize, or: sameImageSize)
        sameCapture = try container.decode(.sameCapture, or: sameCapture)
        minimumScore = try container.decode(.minimumScore, or: minimumScore)
        dateTolerance = try container.decode(.dateTolerance, or: dateTolerance)
        nameThreshold = try container.decode(.nameThreshold, or: nameThreshold)
        imageDistance = try container.decode(.imageDistance, or: imageDistance)
        visualBase = try container.decode(.visualBase, or: visualBase)
    }
}

/// The categories scores are shown in.
public enum ScoreCategory: String, Sendable, CaseIterable {
    case exact, veryHigh, high, possible, low

    public init(_ score: Int) {
        switch score {
        case 100...: self = .exact
        case 90...: self = .veryHigh
        case 75...: self = .high
        case 50...: self = .possible
        default: self = .low
        }
    }

    public var title: String {
        switch self {
        case .exact: "Exact"
        case .veryHigh: "Very high"
        case .high: "High"
        case .possible: "Possible"
        case .low: "Low"
        }
    }
}

extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` when settings saved by an earlier version don't have it.
    func decode<T: Decodable>(_ key: Key, or fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}
