import Foundation
import FileCore

/// One "not duplicates" decision. Without `file`: no two of `paths` are duplicates (a dismissed
/// group). With `file`: that file is not a duplicate of any of `paths` (one file taken out of a
/// group). Paths are standardized file paths, sorted, so the same decision is stored once.
public struct IgnoredMatch: Codable, Hashable, Sendable, Identifiable {
    public let file: String?
    public let paths: [String]

    public var id: Self { self }

    /// Dismisses the whole group.
    public init(group: DuplicateGroup) {
        file = nil
        paths = Array(Set(group.files.map(\.url.path))).sorted()
    }

    /// Takes one file out of the group: it is not a duplicate of the others.
    public init(file: URL, in group: DuplicateGroup) {
        self.file = file.path
        paths = Array(Set(group.files.map(\.url.path)).subtracting([file.path])).sorted()
    }

    /// Paths this decision mentions (what it costs in the saved list).
    var size: Int { paths.count + (file == nil ? 0 : 1) }
}

/// Matches the user marked as not duplicates. They are left out of every later result; a moved or
/// renamed file shows again (the safe direction).
public struct IgnoredMatches: Codable, Sendable, Equatable {
    /// The most paths kept over all decisions; past it, the oldest decisions go.
    public static let maximumPaths = 200_000
    /// The largest file loaded (200,000 long paths).
    public static let maximumFileSize = 64 * 1_024 * 1_024

    /// Oldest first.
    public private(set) var entries: [IgnoredMatch] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// Adds a decision (once); past the limit, the oldest go. A decision larger than the whole limit
    /// is refused (false).
    @discardableResult
    public mutating func add(_ match: IgnoredMatch) -> Bool {
        guard match.size <= Self.maximumPaths else { return false }
        guard !entries.contains(match) else { return true }
        entries.append(match)
        var total = entries.reduce(0) { $0 + $1.size }
        while total > Self.maximumPaths, let oldest = entries.first {
            total -= oldest.size
            entries.removeFirst()
        }
        return true
    }

    public mutating func remove(_ unwanted: Set<IgnoredMatch>) {
        entries.removeAll { unwanted.contains($0) }
    }

    public mutating func removeAll() { entries = [] }

    /// The groups without the ignored matches: each is split again over the matches left, and groups
    /// left with one file disappear. `hidden` counts the groups that changed or went. Ids stay stable
    /// (see `DuplicateGroup.regrouped`).
    public func apply(to groups: [DuplicateGroup]) -> (groups: [DuplicateGroup], hidden: Int) {
        guard !entries.isEmpty else { return (groups, 0) }
        let index = Index(entries)
        var hidden = 0
        var result: [DuplicateGroup] = []
        for group in groups {
            let parts = index.split(group)
            if parts.count == 1, parts[0].id == group.id, parts[0].files.count == group.files.count {
                result.append(group)
            } else {
                hidden += 1
                result += parts
            }
        }
        return (result, hidden)
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    /// The saved list, or nil when the data is damaged.
    public static func decode(_ data: Data) -> IgnoredMatches? {
        guard let decoded = try? JSONDecoder().decode(IgnoredMatches.self, from: data) else { return nil }
        var list = IgnoredMatches()
        for entry in decoded.entries { list.add(entry) }
        return list
    }
}

/// Which decisions mention which path, to tell quickly whether two files may be matched.
private struct Index {
    /// For each path, the decisions whose `paths` hold it.
    private var member: [String: Set<Int>] = [:]
    /// For each path, the decisions taking that file out of a group.
    private var single: [String: Set<Int>] = [:]
    private let groupWide: Set<Int>

    init(_ entries: [IgnoredMatch]) {
        var groupWide = Set<Int>()
        for (number, entry) in entries.enumerated() {
            for path in entry.paths { member[path, default: []].insert(number) }
            if let file = entry.file { single[file, default: []].insert(number) } else { groupWide.insert(number) }
        }
        self.groupWide = groupWide
    }

    func isIgnored(_ one: String, _ other: String) -> Bool {
        let inOne = member[one] ?? [], inOther = member[other] ?? []
        if !inOne.intersection(inOther).isDisjoint(with: groupWide) { return true }
        if let decisions = single[one], !decisions.isDisjoint(with: inOther) { return true }
        if let decisions = single[other], !decisions.isDisjoint(with: inOne) { return true }
        return false
    }

    func split(_ group: DuplicateGroup) -> [DuplicateGroup] {
        let paths = group.files.map(\.url.path)
        guard paths.contains(where: { member[$0] != nil || single[$0] != nil }) else { return [group] }
        switch group.kind {
        case .likelyRelated, .visuallySimilar:
            return group.regrouped(keeping: group.pairs.filter { !isIgnored($0.first.path, $0.second.path) })
        case .identical, .emptyFiles:
            // A group dismissed as a whole: nothing left, without comparing every pair.
            if coveredByOneDecision(Set(paths)) { return [] }
            return group.split(into: linkedParts(group.files))
        }
    }

    private func coveredByOneDecision(_ paths: Set<String>) -> Bool {
        guard let first = paths.first, let candidates = member[first] else { return false }
        return candidates.intersection(groupWide).contains { number in
            paths.allSatisfy { member[$0]?.contains(number) ?? false }
        }
    }

    /// Files linked by matches that aren't ignored (every two files of an identical group match).
    /// Walks the links from each unvisited file, so each file is visited once.
    private func linkedParts(_ files: [FileItem]) -> [[FileItem]] {
        var unvisited = files
        var parts: [[FileItem]] = []
        while let start = unvisited.popLast() {
            var part = [start], queue = [start]
            while let current = queue.popLast() {
                var still: [FileItem] = []
                for other in unvisited {
                    if isIgnored(current.url.path, other.url.path) { still.append(other) } else {
                        part.append(other)
                        queue.append(other)
                    }
                }
                unvisited = still
            }
            parts.append(part)
        }
        return parts
    }
}
