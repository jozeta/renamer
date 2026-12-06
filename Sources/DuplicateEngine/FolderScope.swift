import Foundation
import FileCore

/// The folders a search was given, for showing only matches between them.
public struct FolderScope: Sendable {
    /// Paths with a trailing "/", deepest first, so a file belongs to the deepest folder holding it.
    private let roots: [(prefix: String, url: URL)]

    public init(roots: [URL]) {
        self.roots = roots
            .map { url in
                let path = url.standardizedFileURL.path
                return (path.hasSuffix("/") ? path : path + "/", url.standardizedFileURL)
            }
            .sorted { $0.prefix.count > $1.prefix.count }
    }

    /// The deepest chosen folder holding this file.
    public func root(of url: URL) -> URL? {
        let path = url.standardizedFileURL.path
        return roots.first { path.hasPrefix($0.prefix) }?.url
    }

    /// Only matches between different folders: identical groups whose files are all in one folder go;
    /// heuristic groups lose their pairs within one folder and are split again.
    public func betweenFolders(_ groups: [DuplicateGroup]) -> [DuplicateGroup] {
        groups.flatMap { group -> [DuplicateGroup] in
            switch group.kind {
            case .identical, .emptyFiles:
                return Set(group.files.map { root(of: $0.url) }).count > 1 ? [group] : []
            case .likelyRelated, .visuallySimilar:
                let across = group.pairs.filter { root(of: $0.first) != root(of: $0.second) }
                guard across.count < group.pairs.count else { return [group] }
                let byURL = Dictionary(group.files.map { ($0.url, $0) }) { first, _ in first }
                return Grouping.groups(across, kind: group.kind, items: byURL)
            }
        }
    }
}
