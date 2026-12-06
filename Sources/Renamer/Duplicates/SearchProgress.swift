import Foundation
import DuplicateEngine

/// One progress bar for a whole duplicate search. The engine reports stages and, while reading
/// files, counts per stage; this weighs the stages that run into one fraction that never goes back,
/// and estimates the time left.
struct SearchProgress: Equatable {
    enum Stage: Equatable {
        case collecting, hashing, images, names, grouping

        var title: String {
            switch self {
            case .collecting: ScanStage.collecting.title
            case .hashing: ScanStage.hashing.title
            case .images: ScanStage.comparingImages.title
            case .names: ScanStage.comparingNames.title
            case .grouping: ScanStage.grouping.title
            }
        }

        /// The share of the whole search before renormalising over the stages that run.
        var weight: Double {
            switch self {
            case .collecting: 0.05
            case .hashing: 0.6
            case .images: 0.2
            case .names: 0.1
            case .grouping: 0.05
            }
        }
    }

    let stages: [Stage]
    private(set) var current: Stage = .collecting
    private(set) var fraction: Double = 0
    private(set) var detail = ""
    /// When the first stage with counts began, and how far the bar was then: listing folders has no
    /// count to go by, so the time left is estimated from what came after.
    private var measuredSince: Date?
    private var measuredFrom = 0.0

    init(options: DuplicateScanOptions) {
        var stages: [Stage] = [.collecting]
        if options.findExact { stages.append(.hashing) }
        if options.findSimilarImages { stages.append(.images) }
        if options.findSimilarNames { stages.append(.names) }
        stages.append(.grouping)
        self.stages = stages
    }

    /// "2 of 4: Comparing contents".
    var label: String {
        "\((stages.firstIndex(of: current) ?? 0) + 1) of \(stages.count): \(current.title)"
    }

    mutating func collected(_ found: Int) {
        detail = "\(Self.count(found)) \(found == 1 ? "file" : "files") found"
    }

    mutating func stage(_ stage: ScanStage, now: Date = Date()) {
        let next: Stage = switch stage {
        case .collecting: .collecting
        case .hashing: .hashing
        case .comparingImages: .images
        case .comparingNames: .names
        case .grouping: .grouping
        }
        guard stages.contains(next) else { return }
        current = next
        detail = ""
        advance(within: 0)
        if measuredSince == nil, next != .collecting { (measuredSince, measuredFrom) = (now, fraction) }
    }

    mutating func update(_ progress: HashProgress) {
        let share = progress.total == 0 ? 1 : min(1, Double(progress.done) / Double(progress.total))
        // The quick check is the first 30 % of reading contents, the full check the rest.
        let within: Double = switch progress.stage {
        case .partial: 0.3 * share
        case .full: 0.3 + 0.7 * share
        case .images: share
        }
        let step = switch progress.stage {
        case .partial: "Quick check"
        case .full: "Full check"
        case .images: "Images"
        }
        detail = "\(step): \(Self.count(progress.done)) of \(Self.count(progress.total)) files"
        advance(within: within)
    }

    /// "About 2 minutes left", once there is enough to go on (3 seconds and 5 % into the measured stages).
    func timeLeft(now: Date = Date()) -> String? {
        guard let measuredSince, fraction < 1 else { return nil }
        let elapsed = now.timeIntervalSince(measuredSince)
        let done = fraction - measuredFrom
        guard elapsed >= 3, done >= 0.05 else { return nil }
        return Self.describe(seconds: elapsed * (1 - fraction) / done)
    }

    static func describe(seconds: Double) -> String {
        if seconds < 60 { return "Less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 90 { return minutes == 1 ? "About 1 minute left" : "About \(minutes) minutes left" }
        let hours = Int((seconds / 3_600).rounded())
        return hours == 1 ? "About 1 hour left" : "About \(hours) hours left"
    }

    private mutating func advance(within: Double) {
        let total = stages.map(\.weight).reduce(0, +)
        let done = stages.prefix { $0 != current }.map(\.weight).reduce(0, +)
        let value = (done + current.weight * min(1, max(0, within))) / total
        fraction = min(1, max(fraction, value))
    }

    private static func count(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}
