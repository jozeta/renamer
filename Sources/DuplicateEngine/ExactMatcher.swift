import Foundation
import FileCore

/// Reads file hashes. The real one is `SystemHashReader`; tests inject their own to count reads.
public protocol HashReader: Sendable {
    func partial(_ url: URL, algorithm: HashAlgorithm) throws -> String
    func full(_ url: URL, algorithm: HashAlgorithm, isCancelled: () -> Bool) throws -> String
}

public struct SystemHashReader: HashReader {
    public init() {}

    public func partial(_ url: URL, algorithm: HashAlgorithm) throws -> String {
        try FileHasher.partial(url, algorithm: algorithm)
    }

    public func full(_ url: URL, algorithm: HashAlgorithm, isCancelled: () -> Bool) throws -> String {
        try FileHasher.full(url, algorithm: algorithm, isCancelled: isCancelled)
    }
}

public struct ExactResult: Sendable {
    public let groups: [DuplicateGroup]
    /// Files that could not be read.
    public let issues: [ScanIssue]
    /// iCloud / File Provider items that aren't on this Mac: never read, so not compared by content.
    public let skippedPlaceholders: Int
}

/// Finds files with identical content: same size, then the same partial hash, then the same full
/// hash. Only files still tied after each step are read further.
public struct ExactMatcher: Sendable {
    let algorithm: HashAlgorithm
    let cache: HashCache?
    let concurrency: Int
    let reader: any HashReader

    public init(algorithm: HashAlgorithm = .sha256, cache: HashCache?, concurrency: Int = 4,
                reader: any HashReader = SystemHashReader()) {
        self.algorithm = algorithm
        self.cache = cache
        self.concurrency = max(1, concurrency)
        self.reader = reader
    }

    /// Expects each file once (see `Collector.unique`). Throws `CancellationError` when cancelled.
    public func groups(_ items: [FileItem], progress: @escaping @Sendable (HashProgress) -> Void) async throws -> ExactResult {
        let files = items.filter { !$0.isDirectory && !$0.isSymlink }
        let local = files.filter { !$0.isCloudPlaceholder }
        var groups: [DuplicateGroup] = []
        let empty = local.filter { $0.size == 0 }
        if empty.count >= 2 {
            groups.append(DuplicateGroup(kind: .emptyFiles, files: empty, score: 100,
                                         evidence: [Evidence(criterion: "Size", observed: "0 bytes", contribution: 100)]))
        }

        let sameSize = Dictionary(grouping: local.filter { $0.size > 0 }, by: \.size).values.filter { $0.count >= 2 }
        let partial = try await hash(sameSize.flatMap { $0 }, stage: .partial, progress: progress)

        // Files whose partial hash is the whole file already have their full hash.
        var fullHashes: [URL: String] = [:]
        var needFull: [FileItem] = []
        for group in sameSize {
            let tied = Dictionary(grouping: group.filter { partial.hashes[$0.url] != nil }) { partial.hashes[$0.url] ?? "" }
            for candidates in tied.values where candidates.count >= 2 {
                if (candidates.first?.size ?? 0) <= Int64(FileHasher.partialWindow * 2) {
                    for item in candidates { fullHashes[item.url] = partial.hashes[item.url] }
                } else {
                    needFull += candidates
                }
            }
        }
        let full = try await hash(needFull, stage: .full, progress: progress)
        fullHashes.merge(full.hashes) { first, _ in first }

        let identical = Dictionary(grouping: local.filter { fullHashes[$0.url] != nil }) { "\($0.size):\(fullHashes[$0.url] ?? "")" }
        for files in identical.values where files.count >= 2 {
            let hash = fullHashes[files[0].url]
            groups.append(DuplicateGroup(
                kind: .identical, files: files, score: 100,
                evidence: [Evidence(criterion: "Content", observed: "Same \(algorithm.title) hash", contribution: 100)],
                hash: hash))
        }
        return ExactResult(groups: groups, issues: partial.issues + full.issues,
                           skippedPlaceholders: files.count - local.count)
    }

    private struct Outcome: Sendable {
        let item: FileItem
        let hash: String?
        let issue: ScanIssue?
    }

    /// Hashes the files, at most `concurrency` at a time, using and filling the cache.
    private func hash(_ items: [FileItem], stage: HashProgress.Stage,
                      progress: @escaping @Sendable (HashProgress) -> Void) async throws -> (hashes: [URL: String], issues: [ScanIssue]) {
        guard !items.isEmpty else { return ([:], []) }
        var hashes: [URL: String] = [:]
        var issues: [ScanIssue] = []
        var bytes: Int64 = 0
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            var next = 0
            func addNext() {
                guard next < items.count else { return }
                let item = items[next]
                next += 1
                group.addTask { try autoreleasepool { try hashOne(item, stage: stage) } }
            }
            for _ in 0..<concurrency { addNext() }
            while let outcome = try await group.next() {
                try Task.checkCancellation()
                if let hash = outcome.hash { hashes[outcome.item.url] = hash }
                if let issue = outcome.issue { issues.append(issue) }
                // The quick check reads at most the start and end of each file.
                bytes += stage == .partial ? min(outcome.item.size, Int64(2 * FileHasher.partialWindow)) : outcome.item.size
                progress(HashProgress(stage: stage, done: hashes.count + issues.count, total: items.count, bytes: bytes))
                addNext()
            }
        }
        return (hashes, issues)
    }

    private func hashOne(_ item: FileItem, stage: HashProgress.Stage) throws -> Outcome {
        try Task.checkCancellation()
        let cached = cache?.lookup(item, algorithm: algorithm)
        if stage == .partial, let partial = cached?.partial { return Outcome(item: item, hash: partial, issue: nil) }
        if stage == .full, let full = cached?.full { return Outcome(item: item, hash: full, issue: nil) }
        do {
            switch stage {
            case .partial:
                let partial = try reader.partial(item.url, algorithm: algorithm)
                let isWhole = item.size <= Int64(FileHasher.partialWindow * 2)
                cache?.store(item, algorithm: algorithm, partial: partial, full: isWhole ? partial : nil)
                return Outcome(item: item, hash: partial, issue: nil)
            case .full:
                let full = try reader.full(item.url, algorithm: algorithm, isCancelled: { Task.isCancelled })
                cache?.store(item, algorithm: algorithm, partial: nil, full: full)
                return Outcome(item: item, hash: full, issue: nil)
            case .images:
                return Outcome(item: item, hash: nil, issue: nil) // VisualMatcher's stage; never asked for here
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return Outcome(item: item, hash: nil,
                           issue: ScanIssue(url: item.url, message: "Couldn’t be read: \(error.localizedDescription)"))
        }
    }
}
