import Foundation
import FileCore

/// Builds groups of likely-related or visually similar files from scored pairs.
public enum Grouping {
    public static func likelyRelated(_ pairs: [PairScore], items: [URL: FileItem],
                                     identical: [DuplicateGroup] = []) -> [DuplicateGroup] {
        groups(pairs, kind: .likelyRelated, items: items, identical: identical)
    }

    /// Files linked by pairs form one group (union-find). A group's score is its weakest pair, and
    /// its explanation that pair's evidence, so a weak link is never hidden behind a strong one.
    /// Pairs whose files are already in the same identical group are left out.
    public static func groups(_ pairs: [PairScore], kind: MatchKind, items: [URL: FileItem],
                              identical: [DuplicateGroup] = []) -> [DuplicateGroup] {
        var identicalGroup: [URL: UUID] = [:]
        for group in identical { for file in group.files { identicalGroup[file.url] = group.id } }
        let kept = pairs.filter { pair in
            guard let left = identicalGroup[pair.first], let right = identicalGroup[pair.second] else { return true }
            return left != right
        }

        var parent: [URL: URL] = [:]
        func root(_ url: URL) -> URL {
            var current = url
            while let next = parent[current], next != current { current = next }
            parent[url] = current
            return current
        }
        for pair in kept {
            if parent[pair.first] == nil { parent[pair.first] = pair.first }
            if parent[pair.second] == nil { parent[pair.second] = pair.second }
            let left = root(pair.first), right = root(pair.second)
            if left != right { parent[left] = right }
        }

        let byRoot = Dictionary(grouping: kept) { root($0.first) }
        return byRoot.values.compactMap { groupPairs in
            guard let weakest = groupPairs.min(by: { $0.score < $1.score }) else { return nil }
            let urls = Set(groupPairs.flatMap { [$0.first, $0.second] })
            let files = urls.compactMap { items[$0] }
            guard files.count >= 2 else { return nil }
            return DuplicateGroup(kind: kind, files: files, score: weakest.score,
                                  evidence: weakest.evidence, pairs: groupPairs)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : ($0.files.first?.url.path ?? "") < ($1.files.first?.url.path ?? "") }
    }
}
