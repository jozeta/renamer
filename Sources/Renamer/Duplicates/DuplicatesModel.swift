import Foundation
import Observation
import FileCore
import DuplicateEngine

/// The Duplicates section: what to scan, the scan while it runs, and its result.
@MainActor
@Observable
final class DuplicatesModel {
    enum Source: String, CaseIterable, Identifiable {
        case folders, renamerList
        var id: String { rawValue }
        var title: String {
            switch self {
            case .folders: "Folders"
            case .renamerList: "Files in the Renamer list"
            }
        }
    }

    enum GroupFilter: String, CaseIterable, Identifiable {
        case all, identical, related
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .identical: "Identical"
            case .related: "Likely Related"
            }
        }
    }

    enum Phase {
        case idle
        case collecting(found: Int)
        case scanning(ScanStage, HashProgress?)
        case finished(DuplicateResult)
    }

    var folders: [URL] = []
    var source: Source = .folders
    private(set) var phase: Phase = .idle
    var filter: GroupFilter = .all
    /// Likely-related groups below this are hidden (the Settings value). Identical groups always show.
    var minimumScore: Int {
        get { settings.duplicateOptions.scoring.minimumScore }
        set { settings.duplicateOptions.scoring.minimumScore = newValue }
    }
    var selectedGroupID: UUID?
    /// Folders that could not be read while collecting files.
    private(set) var collectIssues: [ScanIssue] = []

    private let files: FileListModel
    private let settings: AppSettings
    private let cacheURL: URL?
    private var task: Task<Void, Never>?
    private var generation = 0
    /// Opened on the first scan and shared by every later one, so scans never compete for the file.
    private var cache: HashCache?

    init(files: FileListModel, settings: AppSettings, cacheURL: URL? = DuplicatesModel.defaultCacheURL) {
        self.files = files
        self.settings = settings
        self.cacheURL = cacheURL
    }

    static var defaultCacheURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("renamer/hash-cache.sqlite")
    }

    var isScanning: Bool {
        switch phase {
        case .collecting, .scanning: true
        default: false
        }
    }

    var result: DuplicateResult? {
        if case let .finished(result) = phase { return result }
        return nil
    }

    var canStart: Bool {
        guard !isScanning else { return false }
        return source == .folders ? !folders.isEmpty : !files.items.isEmpty
    }

    var visibleGroups: [DuplicateGroup] {
        (result?.groups ?? []).filter { group in
            switch filter {
            case .all: break
            case .identical: guard group.kind == .identical || group.kind == .emptyFiles else { return false }
            case .related: guard group.kind == .likelyRelated || group.kind == .visuallySimilar else { return false }
            }
            return group.kind == .identical || group.kind == .emptyFiles || group.score >= minimumScore
        }
    }

    var selectedGroup: DuplicateGroup? { visibleGroups.first { $0.id == selectedGroupID } }

    func addFolders(_ urls: [URL]) {
        for url in urls where !folders.contains(url) { folders.append(url) }
    }

    func start() {
        guard canStart else { return }
        task?.cancel()
        generation += 1
        let current = generation
        var options = settings.duplicateOptions
        // Score down to 50 whatever the filter, so lowering it on the results shows more without a new scan.
        options.scoring.minimumScore = min(options.scoring.minimumScore, 50)
        let scanOptions = settings.scanOptions
        let listed = files.items
        let roots = folders
        let source = source
        let cacheURL = cacheURL
        collectIssues = []
        selectedGroupID = nil
        phase = .collecting(found: 0)

        task = Task { [weak self] in
            var items = source == .renamerList ? listed : []
            if source == .folders {
                for await event in Scanner(options: scanOptions).scan(roots) {
                    guard let self, self.generation == current else { return }
                    switch event {
                    case .items(let batch):
                        items += batch
                        self.phase = .collecting(found: items.count)
                    case .issue(let issue): self.collectIssues.append(issue)
                    case .progress, .finished: break
                    }
                }
            }
            if self?.cache == nil {
                let opened = await Task.detached { cacheURL.flatMap { try? HashCache(url: $0) } }.value
                if self?.cache == nil { self?.cache = opened }
            }
            let cache = self?.cache
            for await event in DuplicateScan(options: options, cache: cache).run(items) {
                guard let self, self.generation == current else { return }
                switch event {
                case .stage(let stage): self.phase = .scanning(stage, nil)
                case .progress(let progress):
                    if case let .scanning(stage, _) = self.phase { self.phase = .scanning(stage, progress) }
                case .finished(let result): self.phase = .finished(result)
                }
            }
            // Once the result is shown, forget files that no longer exist, so the cache doesn't only grow.
            if let cache { Task.detached(priority: .background) { cache.removeMissing() } }
        }
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        phase = .idle
    }

    /// Back to the setup, keeping the folders.
    func clearResult() {
        guard !isScanning else { return }
        phase = .idle
        selectedGroupID = nil
    }
}
