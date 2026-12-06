import Foundation
import FileCore

/// Two files the user said are not duplicates of each other. The paths are stored sorted, so the
/// order they were given in doesn't matter.
public struct IgnoredPair: Codable, Hashable, Sendable {
    public let first: String
    public let second: String

    public init(_ one: String, _ other: String) {
        (first, second) = one <= other ? (one, other) : (other, one)
    }

    /// File items' URLs are already standardized, so their paths are used as they are.
    init(_ one: URL, _ other: URL) {
        self.init(one.path, other.path)
    }
}

/// Matches the user marked as not duplicates. They are left out of every later result; a moved or
/// renamed file shows again (the safe direction).
public struct IgnoredMatches: Codable, Sendable, Equatable {
    public static let limit = 50_000
    /// The largest file loaded (about 50,000 pairs of long paths).
    public static let maximumFileSize = 32 * 1_024 * 1_024

    /// Oldest first.
    public private(set) var pairs: [IgnoredPair] = []

    public init() {}

    public var isEmpty: Bool { pairs.isEmpty }

    /// Adds pairs not already there; past the limit, the oldest go.
    public mutating func add(_ new: [IgnoredPair]) {
        var known = Set(pairs)
        for pair in new where known.insert(pair).inserted { pairs.append(pair) }
        if pairs.count > Self.limit { pairs.removeFirst(pairs.count - Self.limit) }
    }

    public mutating func remove(_ unwanted: Set<IgnoredPair>) {
        pairs.removeAll { unwanted.contains($0) }
    }

    public mutating func removeAll() { pairs = [] }

    /// Every pair of the group's files.
    public static func pairs(dismissing group: DuplicateGroup) -> [IgnoredPair] {
        let urls = group.files.map(\.url)
        return urls.indices.flatMap { index in urls[(index + 1)...].map { IgnoredPair(urls[index], $0) } }
    }

    /// Every pair of this file and the group's other files.
    public static func pairs(dismissing file: URL, in group: DuplicateGroup) -> [IgnoredPair] {
        group.files.map(\.url).filter { $0 != file }.map { IgnoredPair(file, $0) }
    }

    /// The groups without the ignored matches: each is split again over the pairs left (identical
    /// groups: every pair of their files), and groups left with one file disappear. `hidden` counts
    /// the groups that changed or went. A group that is only made smaller keeps its id.
    public func apply(to groups: [DuplicateGroup]) -> (groups: [DuplicateGroup], hidden: Int) {
        guard !pairs.isEmpty else { return (groups, 0) }
        let ignored = Set(pairs)
        var partners: [String: Set<String>] = [:]
        for pair in pairs {
            partners[pair.first, default: []].insert(pair.second)
            partners[pair.second, default: []].insert(pair.first)
        }
        var hidden = 0
        var result: [DuplicateGroup] = []
        for group in groups {
            let paths = Set(group.files.map(\.url.path))
            let touched = group.files.contains { file in
                partners[file.url.path].map { !$0.isDisjoint(with: paths) } ?? false
            }
            guard touched else {
                result.append(group)
                continue
            }
            hidden += 1
            result += split(group, ignoring: ignored)
        }
        return (result, hidden)
    }

    private func split(_ group: DuplicateGroup, ignoring ignored: Set<IgnoredPair>) -> [DuplicateGroup] {
        switch group.kind {
        case .likelyRelated, .visuallySimilar:
            let kept = group.pairs.filter { !ignored.contains(IgnoredPair($0.first, $0.second)) }
            let byURL = Dictionary(group.files.map { ($0.url, $0) }) { first, _ in first }
            return Grouping.groups(kept, kind: group.kind, items: byURL)
        case .identical, .emptyFiles:
            // Connected parts over every pair that isn't ignored; the largest keeps the group's id.
            var parts: [[FileItem]] = []
            for file in group.files {
                let linked = parts.indices.filter { index in
                    parts[index].contains { !ignored.contains(IgnoredPair($0.url, file.url)) }
                }
                var merged = linked.flatMap { parts[$0] } + [file]
                merged.sort { $0.url.path < $1.url.path }
                for index in linked.reversed() { parts.remove(at: index) }
                parts.append(merged)
            }
            let kept = parts.filter { $0.count >= 2 }
            guard let largest = kept.indices.max(by: { kept[$0].count < kept[$1].count }) else { return [] }
            let removedFromLargest = Set(group.files.map(\.url)).subtracting(kept[largest].map(\.url))
            return kept.indices.flatMap { index -> [DuplicateGroup] in
                if index == largest { return group.removing(removedFromLargest) }
                return [DuplicateGroup(kind: group.kind, files: kept[index], score: group.score, evidence: group.evidence,
                                       hash: group.hash)]
            }
        }
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    /// The saved list, or nil when the data is damaged.
    public static func decode(_ data: Data) -> IgnoredMatches? {
        guard var decoded = try? JSONDecoder().decode(IgnoredMatches.self, from: data) else { return nil }
        if decoded.pairs.count > limit { decoded.pairs.removeFirst(decoded.pairs.count - limit) }
        return decoded
    }
}
