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
    /// Compare images by what they show (perceptual hashes).
    public var findSimilarImages = true
    public var imageAlgorithm: PerceptualAlgorithm = .dct
    /// Only files of these kinds are searched (with `extensions`); both empty means every file.
    public var kinds: Set<FileKind> = []
    /// Extra extensions to search, lower case without a dot ("jpg", "tar.gz"); cleaned when set or loaded.
    public var extensions: [String] = [] {
        didSet {
            let cleaned = Self.cleaned(extensions)
            if cleaned != extensions { extensions = cleaned }
        }
    }

    static func cleaned(_ extensions: [String]) -> [String] {
        var seen = Set<String>()
        return extensions
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public init() {}

    /// Whether the search looks at this file: every file unless kinds or extensions are chosen.
    public func includes(_ item: FileItem) -> Bool {
        guard !kinds.isEmpty || !extensions.isEmpty else { return true }
        if kinds.contains(FileKind.of(item)) { return true }
        let name = item.name.lowercased()
        return extensions.contains { name.hasSuffix("." + $0) }
    }

    /// Keys missing from settings saved by an earlier version keep their defaults.
    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        algorithm = try container.decode(.algorithm, or: algorithm)
        findExact = try container.decode(.findExact, or: findExact)
        findSimilarNames = try container.decode(.findSimilarNames, or: findSimilarNames)
        minimumSize = try container.decode(.minimumSize, or: minimumSize)
        includeEmptyFiles = try container.decode(.includeEmptyFiles, or: includeEmptyFiles)
        concurrency = try container.decode(.concurrency, or: concurrency)
        scoring = try container.decode(.scoring, or: scoring)
        findSimilarImages = try container.decode(.findSimilarImages, or: findSimilarImages)
        imageAlgorithm = try container.decode(.imageAlgorithm, or: imageAlgorithm)
        kinds = try container.decode(.kinds, or: kinds)
        // didSet doesn't run in an initialiser, so clean what was saved here.
        extensions = Self.cleaned(try container.decode(.extensions, or: extensions))
    }
}

public enum ScanStage: String, Sendable {
    case collecting, hashing, comparingImages, comparingNames, grouping

    public var title: String {
        switch self {
        case .collecting: "Collecting files"
        case .hashing: "Comparing contents"
        case .comparingImages: "Comparing images"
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
        let kept = groups.flatMap { $0.removing(urls) }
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
    let pixels: any PixelReader

    public init(options: DuplicateScanOptions, cache: HashCache?, reader: any HashReader = SystemHashReader(),
                pixels: any PixelReader = SystemPixelReader()) {
        self.options = options
        self.cache = cache
        self.reader = reader
        self.pixels = pixels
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
            (item.size == 0 ? options.includeEmptyFiles : item.size >= options.minimumSize) && options.includes(item)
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

        let identical = groups.filter { $0.kind == .identical }
        let byURL = Dictionary(files.map { ($0.url, $0) }) { first, _ in first }
        var visual: [PairScore] = []
        var warnings: [String] = []
        var knownMetadata: [URL: ImageMetadata?] = [:]
        if options.findSimilarImages {
            send(.stage(.comparingImages))
            let matcher = VisualMatcher(algorithm: options.imageAlgorithm, configuration: options.scoring, cache: cache,
                                        concurrency: options.concurrency, reader: pixels)
            let found = try await matcher.pairs(files, identical: identical) { send(.progress($0)) }
            visual = found.pairs
            issues += found.issues
            warnings += found.warnings
            knownMetadata = found.metadata
        }

        let visualGroups = Grouping.groups(visual, kind: .visuallySimilar, items: byURL, identical: identical)
        var related: [PairScore] = []
        if options.findSimilarNames {
            send(.stage(.comparingNames))
            let named = files.filter { $0.size > 0 }
            let (pairs, blockWarnings) = Blocking().candidatePairs(named)
            warnings += blockWarnings
            related = Self.notShownAsAlike(try score(pairs, of: named, metadata: knownMetadata), visual: visual, groups: visualGroups)
        }
        send(.stage(.grouping))
        groups += visualGroups
        groups += Grouping.groups(related, kind: .likelyRelated, items: byURL, identical: identical)
        try Task.checkCancellation()

        let saving = groups.filter { $0.kind == .identical }.reduce(Int64(0)) { $0 + $1.potentialSaving }
        return DuplicateResult(groups: Self.ordered(groups), issues: issues, warnings: warnings, filesCompared: files.count,
                               potentialSaving: saving, skippedPlaceholders: skipped)
    }

    /// Name pairs not already shown as alike: a pair that looks alike is shown once, as visually similar.
    /// That is a direct image pair (its names are in its evidence), or two files in one look-alike group
    /// scoring at least as high (the neighbour cap may have left their own pair out; their name match is
    /// then not shown). A group joined by a weaker chain doesn't hide a stronger name match.
    static func notShownAsAlike(_ related: [PairScore], visual: [PairScore], groups: [DuplicateGroup]) -> [PairScore] {
        struct Key: Hashable { let first: URL, second: URL }
        let alike = Set(visual.flatMap { [Key(first: $0.first, second: $0.second), Key(first: $0.second, second: $0.first)] })
        var groupOf: [URL: Int] = [:]
        for (number, group) in groups.enumerated() { for file in group.files { groupOf[file.url] = number } }
        return related.filter { pair in
            if alike.contains(Key(first: pair.first, second: pair.second)) { return false }
            guard let number = groupOf[pair.first], number == groupOf[pair.second] else { return true }
            return pair.score > groups[number].score
        }
    }

    /// `known` holds image details read already (by the image comparison).
    private func score(_ pairs: [CandidatePair], of files: [FileItem], metadata known: [URL: ImageMetadata?]) throws -> [PairScore] {
        let scorer = MatchScorer(options.scoring)
        var metadata = known
        func imageMetadata(_ url: URL, _ item: FileItem) -> ImageMetadata? {
            if let known = metadata[url] { return known }
            let isImage = item.contentType?.conforms(to: .image) ?? false
            let value = isImage && !item.isCloudPlaceholder ? ImageMetadataReader.read(url) : nil
            metadata[url] = value
            return value
        }
        // Each file's stem once (regular expressions), not once per pair it is in.
        var stems: [Int: String] = [:]
        func stem(_ index: Int) -> String {
            if let known = stems[index] { return known }
            let value = NameNormalizer.copyStem(files[index].name)
            stems[index] = value
            return value
        }
        var scored: [PairScore] = []
        for (index, pair) in pairs.enumerated() {
            if index % 500 == 0 { try Task.checkCancellation() }
            let first = files[pair.first], second = files[pair.second]
            // Foundation's temporary objects are freed per pair, not when the scan's thread ends.
            let score = autoreleasepool {
                let pairStems = MatchScorer.Stems(stem(pair.first), stem(pair.second))
                return scorer.score(first, second, stems: pairStems) { url in
                    url == first.url ? imageMetadata(url, first) : imageMetadata(url, second)
                }
            }
            if let score { scored.append(score) }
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
        scoring.imageDistance = min(max(scoring.imageDistance, 0), 20)
        scoring.visualBase = min(max(scoring.visualBase, 50), 98)
        options.scoring = scoring
        return options
    }
}
