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

    public init() {}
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
