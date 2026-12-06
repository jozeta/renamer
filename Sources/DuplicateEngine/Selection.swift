import Foundation
import FileCore

/// A rule for which file of a group to keep. Rules apply in order; each one narrows the files the
/// earlier rules left tied.
public enum SelectionRule: Codable, Sendable, Hashable {
    /// Earliest modified (then created). Files without a date are never the oldest.
    case keepOldest
    case keepNewest
    case keepLargest
    case keepSmallest
    case keepShortestPath
    /// Keep a file inside the first of these folders that holds one.
    case keepInFolders([String])
    /// Keep a file whose full path matches this pattern (`*` and `?`).
    case keepMatching(String)

    /// The rules that need no settings, for a picker.
    public static let simple: [SelectionRule] = [.keepOldest, .keepNewest, .keepLargest, .keepSmallest, .keepShortestPath]

    public var title: String {
        switch self {
        case .keepOldest: "Keep the oldest"
        case .keepNewest: "Keep the newest"
        case .keepLargest: "Keep the largest"
        case .keepSmallest: "Keep the smallest"
        case .keepShortestPath: "Keep the shortest path"
        case .keepInFolders(let folders): "Keep the one in " + folders.joined(separator: ", then ")
        case .keepMatching(let pattern): "Keep the one matching \(pattern)"
        }
    }

    /// The best of `files` by this rule; all of them when the rule can't tell them apart.
    func narrow(_ files: [FileItem]) -> [FileItem] {
        switch self {
        case .keepOldest: return Self.extreme(Self.extreme(files, \.modified, <), \.created, <)
        case .keepNewest: return Self.extreme(Self.extreme(files, \.modified, >), \.created, >)
        case .keepLargest: return Self.extreme(files, { Optional($0.size) }, >)
        case .keepSmallest: return Self.extreme(files, { Optional($0.size) }, <)
        case .keepShortestPath: return Self.extreme(files, { Optional($0.url.path.count) }, <)
        case .keepInFolders(let folders):
            for folder in folders {
                let prefix = folder.hasSuffix("/") ? folder : folder + "/"
                let inside = files.filter { $0.url.path.hasPrefix(prefix) }
                if !inside.isEmpty { return inside }
            }
            return files
        case .keepMatching(let pattern):
            let matching = files.filter { fnmatch(pattern, $0.url.path, 0) == 0 }
            return matching.isEmpty ? files : matching
        }
    }

    /// The files whose value is best by `better`. Files without a value lose; if none has one, all tie.
    private static func extreme<Value: Comparable>(_ files: [FileItem], _ value: (FileItem) -> Value?,
                                                   _ better: (Value, Value) -> Bool) -> [FileItem] {
        let valued = files.compactMap { file in value(file).map { (file, $0) } }
        guard let best = valued.map(\.1).min(by: better) else { return files }
        return valued.filter { !better(best, $0.1) && !better($0.1, best) }.map(\.0)
    }
}

/// Which files of duplicate groups to keep and which to remove.
public enum Selection {
    /// The file to keep: among the locked files if there are any, the rules in order, then the
    /// shortest path, then path order.
    public static func keeper(in group: DuplicateGroup, rules: [SelectionRule],
                              locked: (URL) -> Bool = { _ in false }) -> URL {
        let lockedFiles = group.files.filter { locked($0.url) }
        var candidates = lockedFiles.isEmpty ? group.files : lockedFiles
        for rule in rules + [.keepShortestPath] where candidates.count > 1 {
            candidates = rule.narrow(candidates)
        }
        return candidates.min { $0.url.path < $1.url.path }?.url ?? group.files[0].url
    }

    /// Every file but the keeper and the locked files. Never the whole group.
    public static func toRemove(in group: DuplicateGroup, rules: [SelectionRule],
                                locked: (URL) -> Bool = { _ in false }) -> Set<URL> {
        guard group.files.count > 1 else { return [] }
        let keep = keeper(in: group, rules: rules, locked: locked)
        return Set(group.files.map(\.url).filter { $0 != keep && !locked($0) })
    }

    /// The group's files that aren't selected, never a locked one. If that would be every file, the
    /// keeper stays out.
    public static func inverted(_ selected: Set<URL>, in group: DuplicateGroup, rules: [SelectionRule],
                                locked: (URL) -> Bool = { _ in false }) -> Set<URL> {
        let all = Set(group.files.map(\.url))
        var result = all.subtracting(selected).filter { !locked($0) }
        if result == all { result.remove(keeper(in: group, rules: rules, locked: locked)) }
        return result
    }

    /// Total size of the selected files, each counted once even when it is in several groups.
    public static func size(of selected: Set<URL>, in groups: [DuplicateGroup]) -> Int64 {
        var sizes: [URL: Int64] = [:]
        for group in groups {
            for file in group.files where selected.contains(file.url) { sizes[file.url] = file.size }
        }
        return sizes.values.reduce(0, +)
    }
}
