import Foundation
import FileCore

/// Why files are in one group.
public enum MatchKind: String, Sendable, Codable {
    /// Same full cryptographic hash: always score 100.
    case identical
    /// Zero-byte files: identical, but kept apart so they don't flood the results.
    case emptyFiles
    /// Similar names and metadata: a heuristic, at most 99.
    case likelyRelated
    /// Similar image content (perceptual hash): a heuristic, at most 99.
    case visuallySimilar

    public var title: String {
        switch self {
        case .identical: "Identical content"
        case .emptyFiles: "Empty files"
        case .likelyRelated: "Likely related"
        case .visuallySimilar: "Visually similar"
        }
    }
}

/// One reason behind a score: what was compared, what was seen, and how many points it gave.
public struct Evidence: Sendable, Equatable, Codable {
    public let criterion: String
    public let observed: String
    public let contribution: Int

    public init(criterion: String, observed: String, contribution: Int) {
        self.criterion = criterion
        self.observed = observed
        self.contribution = contribution
    }
}

/// The score of two files, with its evidence.
public struct PairScore: Sendable, Equatable {
    public let first: URL
    public let second: URL
    public let score: Int
    public let evidence: [Evidence]

    public init(first: URL, second: URL, score: Int, evidence: [Evidence]) {
        self.first = first
        self.second = second
        self.score = score
        self.evidence = evidence
    }
}

/// Files that are, or are likely to be, the same.
public struct DuplicateGroup: Identifiable, Sendable {
    public let id: UUID
    public let kind: MatchKind
    /// Sorted by path.
    public let files: [FileItem]
    /// 0–100. 100 only for identical content; for heuristic groups the lowest pairwise score.
    public let score: Int
    public let evidence: [Evidence]
    /// Every scored pair (heuristic groups only).
    public let pairs: [PairScore]
    /// The full hash shared by every file (identical groups only).
    public let hash: String?

    public init(kind: MatchKind, files: [FileItem], score: Int, evidence: [Evidence], pairs: [PairScore] = [],
                hash: String? = nil) {
        self.init(id: UUID(), kind: kind, files: files, score: score, evidence: evidence, pairs: pairs, hash: hash)
    }

    private init(id: UUID, kind: MatchKind, files: [FileItem], score: Int, evidence: [Evidence], pairs: [PairScore],
                 hash: String?) {
        self.id = id
        self.kind = kind
        self.files = files.sorted { $0.url.path < $1.url.path }
        self.score = score
        self.evidence = evidence
        self.pairs = pairs
        self.hash = hash
    }

    /// What is left of the group without these files: nothing when fewer than two files remain.
    /// A heuristic group is a chain of pairs, so it can fall apart into several groups; each is
    /// scored and explained by its own remaining pairs, and the largest keeps this group's id.
    public func removing(_ urls: Set<URL>) -> [DuplicateGroup] {
        let kept = files.filter { !urls.contains($0.url) }
        guard kept.count < files.count else { return [self] }
        guard kept.count >= 2 else { return [] }
        guard kind == .likelyRelated || kind == .visuallySimilar, !pairs.isEmpty else {
            return [DuplicateGroup(id: id, kind: kind, files: kept, score: score, evidence: evidence, pairs: pairs, hash: hash)]
        }
        let keptPairs = pairs.filter { !urls.contains($0.first) && !urls.contains($0.second) }
        let byURL = Dictionary(kept.map { ($0.url, $0) }) { first, _ in first }
        let parts = Grouping.groups(keptPairs, kind: kind, items: byURL)
        guard let largest = parts.indices.max(by: { parts[$0].files.count < parts[$1].files.count }) else { return [] }
        return parts.enumerated().map { index, part in
            guard index == largest else { return part }
            return DuplicateGroup(id: id, kind: kind, files: part.files, score: part.score, evidence: part.evidence,
                                  pairs: part.pairs, hash: hash)
        }
    }

    public var totalSize: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Space freed by keeping only the largest file. "Up to": APFS clones share storage.
    public var potentialSaving: Int64 { totalSize - (files.map(\.size).max() ?? 0) }
}

/// How far hashing has got.
public struct HashProgress: Sendable, Equatable {
    /// The quick check (start and end), the full content, or images (perceptual hashes).
    public enum Stage: String, Sendable { case partial, full, images }
    public let stage: Stage
    public let done: Int
    public let total: Int
    public let bytes: Int64
}
