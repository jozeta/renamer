import Foundation
import UniformTypeIdentifiers
import FileCore

public struct DuplicateScanOptions: Codable, Sendable, Equatable {
    public var algorithm: HashAlgorithm = .sha256
    public var findExact = true
    public var findSimilarNames = true
    /// Files smaller than this (bytes) are left out. Empty files are governed by `includeEmptyFiles`.
    public var minimumSize: Int64 = 1
    public var includeEmptyFiles = true
    /// Files read at the same time.
    public var concurrency = 4
    public var scoring = ScoringConfiguration()

    public init() {}
}

public enum ScanStage: String, Sendable {
    case collecting, hashing, comparingNames, grouping

    public var title: String {
        switch self {
        case .collecting: "Collecting files"
        case .hashing: "Comparing contents"
        case .comparingNames: "Comparing names and details"
        case .grouping: "Grouping"
        }
    }
}

public enum DuplicateScanEvent: Sendable {
    case stage(ScanStage)
    case progress(HashProgress)
    case finished(DuplicateResult)
}

public struct DuplicateResult: Sendable {
    /// Identical groups first, then likely related, then empty files; each by score, then saving.
    public let groups: [DuplicateGroup]
    public let issues: [ScanIssue]
    public let warnings: [String]
    /// Files taken into account (each file once).
    public let filesCompared: Int
    /// Space freed by keeping one file of every identical group. "Up to": APFS clones share storage.
    public let potentialSaving: Int64
    /// Files in iCloud or another cloud folder that aren't on this Mac: compared by name only.
    public let skippedPlaceholders: Int

    /// The result once these files are gone (moved to the Trash, say): groups left with one file
    /// disappear, and the saving is counted again.
    public func removing(_ urls: Set<URL>) -> DuplicateResult {
        let kept = groups.compactMap { $0.removing(urls) }
        let saving = kept.filter { $0.kind == .identical }.reduce(0) { $0 + $1.potentialSaving }
        return DuplicateResult(groups: kept, issues: issues, warnings: warnings, filesCompared: filesCompared,
                               potentialSaving: saving, skippedPlaceholders: skippedPlaceholders)
    }
}

/// One duplicate scan: collect, hash, compare names, group. Runs off the main thread and stops as
/// soon as the stream's consumer goes away or is cancelled; a cancelled scan sends no result.
public struct DuplicateScan: Sendable {
    public let options: DuplicateScanOptions
    let cache: HashCache?
    let reader: any HashReader

    public init(options: DuplicateScanOptions, cache: HashCache?, reader: any HashReader = SystemHashReader()) {
        self.options = options
        self.cache = cache
        self.reader = reader
    }

    public func run(_ items: [FileItem]) -> AsyncStream<DuplicateScanEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                if let result = try? await scan(items, send: { continuation.yield($0) }) {
                    continuation.yield(.finished(result))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func scan(_ items: [FileItem], send: @escaping @Sendable (DuplicateScanEvent) -> Void) async throws -> DuplicateResult {
        send(.stage(.collecting))
        let files = Collector.unique(items).filter { item in
            item.size == 0 ? options.includeEmptyFiles : item.size >= options.minimumSize
        }

        var groups: [DuplicateGroup] = []
        var issues: [ScanIssue] = []
        var skipped = files.filter(\.isCloudPlaceholder).count
        if options.findExact {
            send(.stage(.hashing))
            let matcher = ExactMatcher(algorithm: options.algorithm, cache: cache, concurrency: options.concurrency, reader: reader)
            let exact = try await matcher.groups(files) { send(.progress($0)) }
            groups = exact.groups
            issues = exact.issues
            skipped = exact.skippedPlaceholders
        }

        var warnings: [String] = []
        if options.findSimilarNames {
            send(.stage(.comparingNames))
            let named = files.filter { $0.size > 0 }
            let (pairs, blockWarnings) = Blocking().candidatePairs(named)
            warnings = blockWarnings
            let scored = try score(pairs, of: named)
            send(.stage(.grouping))
            let byURL = Dictionary(named.map { ($0.url, $0) }) { first, _ in first }
            groups += Grouping.likelyRelated(scored, items: byURL, identical: groups.filter { $0.kind == .identical })
        }
        try Task.checkCancellation()

        let saving = groups.filter { $0.kind == .identical }.reduce(Int64(0)) { $0 + $1.potentialSaving }
        return DuplicateResult(groups: Self.ordered(groups), issues: issues, warnings: warnings, filesCompared: files.count,
                               potentialSaving: saving, skippedPlaceholders: skipped)
    }

    private func score(_ pairs: [CandidatePair], of files: [FileItem]) throws -> [PairScore] {
        let scorer = MatchScorer(options.scoring)
        var metadata: [URL: ImageMetadata?] = [:]
        func imageMetadata(_ url: URL, _ item: FileItem) -> ImageMetadata? {
            if let known = metadata[url] { return known }
            let isImage = item.contentType?.conforms(to: .image) ?? false
            let value = isImage && !item.isCloudPlaceholder ? ImageMetadataReader.read(url) : nil
            metadata[url] = value
            return value
        }
        var scored: [PairScore] = []
        for (index, pair) in pairs.enumerated() {
            if index % 500 == 0 { try Task.checkCancellation() }
            let first = files[pair.first], second = files[pair.second]
            let lookup = [first.url: first, second.url: second]
            if let score = scorer.score(first, second, metadata: { url in lookup[url].flatMap { imageMetadata(url, $0) } }) {
                scored.append(score)
            }
        }
        return scored
    }

    private static func ordered(_ groups: [DuplicateGroup]) -> [DuplicateGroup] {
        func rank(_ kind: MatchKind) -> Int {
            switch kind {
            case .identical: 0
            case .visuallySimilar: 1
            case .likelyRelated: 2
            case .emptyFiles: 3
            }
        }
        return groups.sorted { lhs, rhs in
            if rank(lhs.kind) != rank(rhs.kind) { return rank(lhs.kind) < rank(rhs.kind) }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.potentialSaving > rhs.potentialSaving
        }
    }
}

public extension DuplicateScanOptions {
    /// The options with every value in its allowed range: stored settings are not trusted blindly.
    func clamped() -> DuplicateScanOptions {
        var options = self
        options.concurrency = min(max(concurrency, 1), 16)
        options.minimumSize = max(minimumSize, 0)
        var scoring = options.scoring
        for weight in [\ScoringConfiguration.sameName, \.similarName, \.sameSize, \.similarSize, \.sameType,
                       \.sameDates, \.sameImageSize, \.sameCapture] {
            scoring[keyPath: weight] = min(max(scoring[keyPath: weight], 0), 100)
        }
        scoring.minimumScore = min(max(scoring.minimumScore, 1), 99)
        scoring.dateTolerance = min(max(scoring.dateTolerance, 0), 86_400)
        scoring.nameThreshold = min(max(scoring.nameThreshold, 0.5), 1)
        options.scoring = scoring
        return options
    }
}
