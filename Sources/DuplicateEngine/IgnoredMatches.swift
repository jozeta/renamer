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
public struct IgnoredMatches: Codable, Sendable {
    /// The most paths kept over all decisions; past it, the oldest decisions go.
    public static let maximumPaths = 200_000
    /// The largest file loaded (200,000 long paths).
    public static let maximumFileSize = 64 * 1_024 * 1_024

    /// Oldest first.
    public private(set) var entries: [IgnoredMatch] = []
    /// The same decisions as a set, and their paths counted, so adding stays quick.
    private var known = Set<IgnoredMatch>()
    private var totalPaths = 0

    private enum CodingKeys: String, CodingKey { case entries }

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        merge(try container.decode([IgnoredMatch].self, forKey: .entries))
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// Adds a decision (once); past the limit, the oldest go. A decision larger than the whole limit
    /// is refused (false).
    @discardableResult
    public mutating func add(_ match: IgnoredMatch) -> Bool {
        guard match.size <= Self.maximumPaths else { return false }
        guard known.insert(match).inserted else { return true }
        entries.append(match)
        totalPaths += match.size
        trim()
        return true
    }

    /// Adds many decisions (oldest first) and trims once.
    public mutating func merge(_ new: [IgnoredMatch]) {
        for match in new where match.size <= Self.maximumPaths && known.insert(match).inserted {
            entries.append(match)
            totalPaths += match.size
        }
        trim()
    }

    private mutating func trim() {
        guard totalPaths > Self.maximumPaths else { return }
        var drop = 0
        while totalPaths > Self.maximumPaths, drop < entries.count {
            totalPaths -= entries[drop].size
            known.remove(entries[drop])
            drop += 1
        }
        entries.removeFirst(drop)
    }

    public mutating func remove(_ unwanted: Set<IgnoredMatch>) {
        entries.removeAll { unwanted.contains($0) }
        known.subtract(unwanted)
        totalPaths = entries.reduce(0) { $0 + $1.size }
    }

    public mutating func removeAll() {
        entries = []
        known = []
        totalPaths = 0
    }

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

    /// The list as saved, at most `limit` bytes (what `decode`'s reader accepts): past it, the
    /// oldest decisions are left out, so the file can always be read again.
    public func encoded(limit: Int = maximumFileSize) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var kept = entries[...]
        while true {
            let data = (try? encoder.encode(["entries": Array(kept)])) ?? Data()
            if data.count <= limit || kept.isEmpty { return data }
            // Drop in proportion to the excess, at least one decision.
            let excess = Double(data.count - limit) / Double(data.count)
            kept = kept.dropFirst(max(1, Int((Double(kept.count) * excess).rounded(.up))))
        }
    }

    /// The saved list, or nil when the data is damaged.
    public static func decode(_ data: Data) -> IgnoredMatches? {
        try? JSONDecoder().decode(IgnoredMatches.self, from: data)
    }
}

extension IgnoredMatches: Equatable {
    public static func == (lhs: IgnoredMatches, rhs: IgnoredMatches) -> Bool { lhs.entries == rhs.entries }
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
            let bucket = buckets(group.files)
            return group.regrouped(keeping: group.pairs.filter {
                bucket[$0.first] == bucket[$0.second] && !isIgnored($0.first.path, $0.second.path)
            })
        case .identical, .emptyFiles:
            // A group dismissed as a whole: nothing left, without comparing every pair.
            if coveredByOneDecision(Set(paths)) { return [] }
            let bucket = buckets(group.files)
            let parts = Dictionary(grouping: group.files) { bucket[$0.url] ?? 0 }.values.map { Array($0) }
            return group.split(into: parts)
        }
    }

    private func coveredByOneDecision(_ paths: Set<String>) -> Bool {
        guard let first = paths.first, let candidates = member[first] else { return false }
        return candidates.intersection(groupWide).contains { number in
            paths.allSatisfy { member[$0]?.contains(number) ?? false }
        }
    }

    /// Puts each file in the first part holding no file it was dismissed against, so no part ever
    /// holds two files the user said aren't duplicates (a new copy can't bring them together).
    private func buckets(_ files: [FileItem]) -> [URL: Int] {
        var parts: [[String]] = []
        var bucket: [URL: Int] = [:]
        for file in files {
            let path = file.url.path
            let index = parts.firstIndex { part in !part.contains { isIgnored($0, path) } } ?? parts.count
            if index == parts.count { parts.append([]) }
            parts[index].append(path)
            bucket[file.url] = index
        }
        return bucket
    }
}
