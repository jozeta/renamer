import Foundation
import FileCore

/// Two items (by index) worth comparing; `first` < `second`.
public struct CandidatePair: Hashable, Sendable, Comparable {
    public let first: Int
    public let second: Int

    public init(_ first: Int, _ second: Int) {
        self.first = min(first, second)
        self.second = max(first, second)
    }

    public static func < (lhs: CandidatePair, rhs: CandidatePair) -> Bool {
        (lhs.first, lhs.second) < (rhs.first, rhs.second)
    }
}

/// Picks the pairs of files worth comparing by name, instead of every pair (n² for a big library).
/// Files are put in blocks by their normalized name and by its first word; only files in the same
/// block are compared. A block larger than `maxBlockSize` is compared only between neighbours in
/// name order (`window` each), with a warning.
public struct Blocking: Sendable {
    public let maxBlockSize: Int
    public let window: Int

    public init(maxBlockSize: Int = 500, window: Int = 50) {
        self.maxBlockSize = max(2, maxBlockSize)
        self.window = max(1, window)
    }

    public func candidatePairs(_ items: [FileItem]) -> (pairs: [CandidatePair], warnings: [String]) {
        var blocks: [String: [Int]] = [:]
        var stems: [String] = []
        for (index, item) in items.enumerated() {
            let stem = autoreleasepool { NameNormalizer.stem(item.name) }
            stems.append(stem)
            blocks["name:" + stem, default: []].append(index)
            if let word = stem.split(separator: " ").first, word.count >= 3, word != Substring(stem) {
                blocks["word:" + word, default: []].append(index)
            }
        }
        var pairs: Set<CandidatePair> = []
        var warnings: [String] = []
        for (key, members) in blocks.sorted(by: { $0.key < $1.key }) where members.count >= 2 {
            if members.count <= maxBlockSize {
                for (offset, first) in members.enumerated() {
                    for second in members[(offset + 1)...] { pairs.insert(CandidatePair(first, second)) }
                }
            } else {
                let ordered = members.sorted { stems[$0] < stems[$1] }
                for (offset, first) in ordered.enumerated() {
                    for second in ordered[(offset + 1)..<min(ordered.count, offset + 1 + window)] {
                        pairs.insert(CandidatePair(first, second))
                    }
                }
                let label = key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key
                warnings.append("\(members.count) files are named like “\(label)”; each was compared only with the "
                                + "\(window) nearest in name order.")
            }
        }
        return (pairs.sorted(), warnings)
    }
}
