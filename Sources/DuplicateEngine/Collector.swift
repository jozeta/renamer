import Foundation
import FileCore

/// The files a duplicate scan compares: each file once.
public enum Collector {
    /// Drops folders, packages (apps, photo libraries: folders, not compared as files) and symlinks
    /// (a link isn't a copy of what it points to), and keeps one entry per file: the same path listed
    /// twice, or hard links (one file with several names on the same volume), are the same file and
    /// never duplicates of each other. Keeps the first occurrence, in order.
    public static func unique(_ items: [FileItem]) -> [FileItem] {
        var seenPaths: Set<String> = []
        var seenFiles: Set<String> = []
        return items.filter { item in
            guard !item.isDirectory, !item.isPackage, !item.isSymlink else { return false }
            guard seenPaths.insert(item.url.path).inserted else { return false }
            if let fileID = item.fileID, let volume = item.volumeID {
                return seenFiles.insert("\(volume):\(fileID)").inserted
            }
            return true
        }
    }
}

/// Names reduced to what matters for comparing them.
public enum NameNormalizer {
    /// The blocking key: lowercased, accents removed, `_ - .` as spaces, and copy markers and short
    /// number suffixes (` (1)`, ` copy 2`, `_001`) removed. Finds candidates; too coarse to score
    /// on, since "chapter 1" and "chapter 2" share it.
    public static func stem(_ name: String) -> String {
        strip(copyStem(name), patterns: copyMarkers + [#"\s+\d{1,3}$"#])
    }

    /// For scoring: like `stem`, but only real copy markers are removed (` (1)`, ` copy`, ` copy 2`),
    /// so numbered names stay apart.
    public static func copyStem(_ name: String) -> String {
        let stem = NameParts.split(name, policy: .lastWithCompound).stem
        let folded = stem.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let spaced = folded.replacingOccurrences(of: #"[_\-.\s]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return strip(spaced, patterns: copyMarkers)
    }

    private static let copyMarkers = [#"\s*\(\d+\)$"#, #"\s+copy(\s+\d+)?$"#]

    /// Removes matching suffixes until none is left, but never down to nothing.
    private static func strip(_ text: String, patterns: [String]) -> String {
        var result = text
        var changed = true
        while changed {
            changed = false
            for pattern in patterns {
                let stripped = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                if stripped != result && !stripped.isEmpty {
                    result = stripped
                    changed = true
                }
            }
        }
        return result
    }
}
