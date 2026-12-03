import Foundation

/// Walks folders and reports what it finds as a stream of events. Runs off the caller's actor;
/// stopping the consumer (breaking out of the loop or cancelling its task) stops the walk.
public struct Scanner: Sendable {
    public let options: ScanOptions
    static let batchSize = 500
    static let progressInterval: TimeInterval = 0.1

    public init(options: ScanOptions) {
        self.options = options
    }

    public func scan(_ roots: [URL]) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let options = options
            let task = Task.detached(priority: .utility) {
                var walk = Walk(options: options, continuation: continuation)
                walk.run(roots)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The state of one scan. Iterative depth-first walk, so very deep trees can't overflow the stack.
private struct Walk {
    let options: ScanOptions
    let continuation: AsyncStream<ScanEvent>.Continuation
    let excluded: [[String]]
    let includeExtensions: Set<String>
    let excludeExtensions: Set<String>

    var progress = ScanProgress()
    var batch: [FileItem] = []
    var lastProgress = Date.distantPast
    /// Folders (and followed link targets) already seen, by (volume, file ID): breaks symlink loops.
    var visited = Set<String>()
    var emittedPaths = Set<String>()

    init(options: ScanOptions, continuation: AsyncStream<ScanEvent>.Continuation) {
        self.options = options
        self.continuation = continuation
        excluded = options.excludedFolders.map { Self.components($0) }
        includeExtensions = Set(options.includeExtensions.map { $0.lowercased() })
        excludeExtensions = Set(options.excludeExtensions.map { $0.lowercased() })
    }

    mutating func run(_ roots: [URL]) {
        var stack: [(url: URL, depth: Int)] = []

        for root in roots {
            guard let item = load(root) else { continue }
            if item.isDirectory && !(item.isPackage && !options.descendIntoPackages) {
                markVisited(item)
                stack.append((item.url, 0))
            } else if item.isSymlink && options.followSymlinks {
                follow(item, depth: 0, stack: &stack)
            } else {
                consider(item)
            }
        }

        while let (folder, depth) = stack.popLast() {
            if Task.isCancelled { return }
            progress.foldersVisited += 1
            progress.currentPath = folder.path
            // Foundation's temporary objects (resource values, bridged strings) are freed per folder;
            // this thread has no run loop to drain them otherwise.
            autoreleasepool { visit(folder, depth: depth, stack: &stack) }
            reportProgressIfDue()
        }

        flush()
        continuation.yield(.finished(progress))
    }

    private mutating func visit(_ folder: URL, depth: Int, stack: inout [(url: URL, depth: Int)]) {
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(FileItem.resourceKeys), options: [])
        } catch {
            report(folder, error)
            return
        }

        let childDepth = depth + 1
        let parentName = FileItem.folderName(folder)
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if Task.isCancelled { return }
            handle(child, in: (folder, parentName), depth: childDepth, stack: &stack)
        }
    }

    private mutating func handle(_ child: URL, in parent: (folder: URL, name: String), depth: Int,
                                 stack: inout [(url: URL, depth: Int)]) {
        guard let item = load(child, in: parent) else { return }
        if item.isHidden && !options.includeHidden { return }

        if item.isSymlink {
            if options.followSymlinks {
                follow(item, depth: depth, stack: &stack)
            } else {
                consider(item)
            }
        } else if item.isDirectory && !(item.isPackage && !options.descendIntoPackages) {
            if isExcluded(item.url) { return }
            if options.includeFolders { emit(item) }
            // Folders at the depth limit are listed (if asked) but never read: reading them could
            // fail or trigger a privacy prompt for a folder the user didn't ask to scan.
            guard canDescend(from: depth) else { return }
            markVisited(item)
            stack.append((item.url, depth))
        } else {
            consider(item)
        }
    }

    /// Follows a symbolic link: a folder target is walked (once), a file target is considered (once).
    private mutating func follow(_ link: FileItem, depth: Int, stack: inout [(url: URL, depth: Int)]) {
        let target = link.url.resolvingSymlinksInPath()
        guard let item = load(target) else { return }
        guard !wasVisited(item) else { return }
        markVisited(item)
        if item.isDirectory && !(item.isPackage && !options.descendIntoPackages) {
            if isExcluded(item.url) || !canDescend(from: depth) { return }
            stack.append((item.url, depth))
        } else {
            consider(item)
        }
    }

    /// Applies the file filters, then emits.
    private mutating func consider(_ item: FileItem) {
        // Deduplicated by path, not by inode: hard links are separate names that can each be renamed.
        guard emittedPaths.insert(item.url.path).inserted else { return }
        let ext = item.nameParts().ext.lowercased()
        let lastExt = item.url.pathExtension.lowercased()
        if !includeExtensions.isEmpty && !includeExtensions.contains(ext) && !includeExtensions.contains(lastExt) {
            return
        }
        if excludeExtensions.contains(ext) || excludeExtensions.contains(lastExt) { return }
        if let minSize = options.minSize, item.size < minSize { return }
        if let maxSize = options.maxSize, item.size > maxSize { return }
        progress.filesFound += 1
        emit(item)
    }

    private mutating func emit(_ item: FileItem) {
        batch.append(item)
        if batch.count >= Scanner.batchSize { flush() }
    }

    private mutating func flush() {
        guard !batch.isEmpty else { return }
        continuation.yield(.items(batch))
        batch.removeAll(keepingCapacity: true)
    }

    private mutating func reportProgressIfDue() {
        let now = Date()
        guard now.timeIntervalSince(lastProgress) >= Scanner.progressInterval else { return }
        lastProgress = now
        flush()
        continuation.yield(.progress(progress))
    }

    /// A root (checked and standardized), or a listed child of `parent`.
    private mutating func load(_ url: URL, in parent: (folder: URL, name: String)? = nil) -> FileItem? {
        do {
            if let parent { return try FileItem.load(listed: url, in: parent.folder, parentName: parent.name) }
            return try FileItem.load(url)
        } catch {
            report(url, error)
            return nil
        }
    }

    private mutating func report(_ url: URL, _ error: Error) {
        progress.issues += 1
        continuation.yield(.issue(ScanIssue(url: url.standardizedFileURL, message: error.localizedDescription)))
    }

    private func key(_ item: FileItem) -> String? {
        guard let fileID = item.fileID else { return nil }
        return "\(item.volumeID ?? "-"):\(fileID)"
    }

    private func wasVisited(_ item: FileItem) -> Bool {
        key(item).map(visited.contains) ?? false
    }

    private mutating func markVisited(_ item: FileItem) {
        if let key = key(item) { visited.insert(key) }
    }

    private func canDescend(from depth: Int) -> Bool {
        options.effectiveMaxDepth.map { depth < $0 } ?? true
    }

    private func isExcluded(_ url: URL) -> Bool {
        let target = Self.components(url)
        return excluded.contains { target.starts(with: $0) }
    }

    private static func components(_ url: URL) -> [String] {
        url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    }
}
