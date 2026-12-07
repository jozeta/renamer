import Foundation
import Observation
import FileCore
import DuplicateEngine
import History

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
        case all, identical, visual, related
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .identical: "Identical"
            case .visual: "Visually Similar"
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
    /// The whole search's progress while it runs.
    private(set) var progress: SearchProgress?
    /// Shows only groups with a file of these kinds; empty shows all. A display filter: no new search.
    var kindFilter: Set<FileKind> = []
    /// Each group's kinds of file, worked out once per result off the main thread.
    var groupKinds: [UUID: Set<FileKind>] = [:]
    /// Likely-related groups below this are hidden (the Settings value). Identical groups always show.
    var minimumScore: Int {
        get { settings.duplicateOptions.scoring.minimumScore }
        set { settings.duplicateOptions.scoring.minimumScore = newValue }
    }
    var selectedGroupID: UUID?
    /// Folders that could not be read while collecting files.
    private(set) var collectIssues: [ScanIssue] = []
    /// Files chosen for removal. Rules fill it in identical groups only; the user changes it freely.
    private(set) var selected: Set<URL> = []
    /// A removal is running.
    private(set) var isRemoving = false
    /// Folders whose files are never chosen for removal (for this search setup only, not saved).
    /// Set only through `setLocked` (DuplicatesModel+Shown.swift).
    var lockedFolders: Set<URL> = []
    /// Shows only matches between the chosen folders. A results filter: no new search.
    var betweenFolders = false {
        didSet { if betweenFolders != oldValue { refreshShown() } }
    }
    /// The result's groups after the results filters that split groups ("between folders"), worked
    /// out off the main thread whenever the result or those filters change.
    var shownGroups: [DuplicateGroup] = []
    /// The folders the current result was searched in (empty when it came from the Renamer list).
    private(set) var searchedFolders: [URL] = []
    var shownTask: Task<Void, Never>?
    var shownGeneration = 0
    /// Why each protected file in the shown groups is protected, worked out with them (resolving
    /// paths is too slow for the main thread on a large result).
    var protectedReasons: [URL: String] = [:]
    /// The locked folders' paths with a trailing "/".
    var lockedPrefixes: [String] = []

    private let files: FileListModel
    let settings: AppSettings
    private let history: HistoryModel
    private let cacheURL: URL?
    /// Matches marked "not duplicates", left out of every result. Changed through `dismiss` and
    /// `forgetIgnored` (DuplicatesModel+Ignored.swift).
    var ignored = IgnoredMatches()
    /// Why the saved list couldn't be read or saved, once.
    var ignoredWarning: String?
    /// Groups of the current result hidden or split because of `ignored`.
    var hiddenByIgnore = 0
    let ignoredFile: AppDataFile?
    var loadTask: Task<Void, Never>?
    var saveTask: Task<Void, Never>?
    /// Whether a file's drive has a Trash (replaced in tests).
    var trashCheck: @Sendable (URL) -> Bool = { FileOperations.hasTrash(for: $0) }
    private var task: Task<Void, Never>?
    private var generation = 0
    /// Opened on the first scan and shared by every later one, so scans never compete for the file.
    private var cache: HashCache?

    /// - Parameter ignoredFile: where the "not duplicates" list is kept; nil keeps it in memory only.
    init(files: FileListModel, settings: AppSettings, history: HistoryModel,
         cacheURL: URL? = DuplicatesModel.defaultCacheURL, ignoredFile: AppDataFile? = nil) {
        self.files = files
        self.settings = settings
        self.history = history
        self.cacheURL = cacheURL
        self.ignoredFile = ignoredFile
        loadIgnored()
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
        // Not during a removal either: a new scan would list files on their way to the Trash.
        guard !isScanning, !isRemoving else { return false }
        return source == .folders ? !folders.isEmpty : !files.items.isEmpty
    }

    var visibleGroups: [DuplicateGroup] {
        shownGroups.filter { group in
            guard kindFilter.isEmpty || !(groupKinds[group.id] ?? Self.kinds(of: group)).isDisjoint(with: kindFilter) else {
                return false
            }
            switch filter {
            case .all: break
            case .identical: guard group.kind == .identical || group.kind == .emptyFiles else { return false }
            case .visual: guard group.kind == .visuallySimilar else { return false }
            case .related: guard group.kind == .likelyRelated else { return false }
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
        selected = []
        shownGroups = []
        searchedFolders = source == .folders ? roots : []
        phase = .collecting(found: 0)
        progress = SearchProgress(options: options)

        task = Task { [weak self] in
            var items = source == .renamerList ? listed : []
            if source == .folders {
                for await event in Scanner(options: scanOptions).scan(roots) {
                    guard let self, self.generation == current else { return }
                    switch event {
                    case .items(let batch):
                        items += batch
                        self.phase = .collecting(found: items.count)
                        self.progress?.collected(items.count)
                    case .issue(let issue): self.collectIssues.append(issue)
                    case .progress, .finished: break
                    }
                }
            }
            await self?.loadTask?.value
            if self?.cache == nil {
                let opened = await Task.detached { cacheURL.flatMap { try? HashCache(url: $0) } }.value
                if self?.cache == nil { self?.cache = opened }
            }
            let cache = self?.cache
            for await event in DuplicateScan(options: options, cache: cache).run(items) {
                guard let self, await self.handle(event, generation: current) else { return }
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
        guard !isScanning, !isRemoving else { return }
        phase = .idle
        selectedGroupID = nil
        selected = []
    }

    // MARK: Choosing what to remove

    var rules: [SelectionRule] {
        get { settings.selectionRules }
        set {
            settings.selectionRules = newValue.isEmpty ? AppSettings.defaultSelectionRules : newValue
            // Choose again, so the file now marked "keep" is never left chosen for removal. Other
            // groups get nothing new chosen; only the file they now keep is taken off, unless an
            // identical group chose it (it is a copy, whatever it is like elsewhere).
            let copies = applyRules(to: nil)
            for group in shownGroups where group.kind != .identical {
                let kept = keeper(of: group)
                if !copies.contains(kept) {
                    selected.remove(kept)
                } else if group.files.allSatisfy({ selected.contains($0.url) }) {
                    // Never the whole group: the files chosen by hand in it are taken off. (When every
                    // file in it is a chosen copy, each one's content stays in its identical group.)
                    selected.subtract(group.files.map(\.url).filter { !copies.contains($0) })
                }
            }
        }
    }

    /// The file the rules would keep.
    func keeper(of group: DuplicateGroup) -> URL { Selection.keeper(in: group, rules: rules, locked: isLocked) }

    func isSelected(_ url: URL) -> Bool { selected.contains(url) }

    /// Chooses or unchooses a file; a locked one is never chosen.
    func toggle(_ url: URL) {
        if selected.remove(url) == nil, !isLocked(url) { selected.insert(url) }
    }

    /// Selects every file but the keeper: in one group, or (nil) in every identical group. Groups of
    /// likely-related files are never selected automatically, only when the user applies a rule to one.
    /// Returns the files it chose.
    @discardableResult
    func applyRules(to group: DuplicateGroup?) -> Set<URL> {
        let groups = group.map { [$0] } ?? shownGroups.filter { $0.kind == .identical }
        var chosen = Set<URL>()
        for group in groups {
            let remove = Selection.toRemove(in: group, rules: rules, locked: isLocked)
            selected.subtract(group.files.map(\.url))
            selected.formUnion(remove)
            chosen.formUnion(remove)
        }
        return chosen
    }

    /// Swaps selected and unselected files in a group, never ending with all of them selected.
    func invert(_ group: DuplicateGroup) {
        let urls = Set(group.files.map(\.url))
        let inverted = Selection.inverted(selected.intersection(urls), in: group, rules: rules, locked: isLocked)
        selected.subtract(urls)
        selected.formUnion(inverted)
    }

    func clearSelection() { selected = [] }

    /// Takes locked files out of the selection (after a folder was locked).
    func unchooseLocked() { selected = selected.filter { !isLocked($0) } }

    /// Takes these files out of the selection.
    func unchoose(_ urls: [URL]) { selected.subtract(urls) }

    /// Removes the confirmed files, then takes them out of the result and the Renamer list.
    func remove(_ plan: RemovalPlan, permanently: Bool) async -> RemovalOutcome {
        isRemoving = true
        defer { isRemoving = false }
        let started = generation
        let outcome = await history.remove(plan.items, permanently: permanently, protected: settings.protectedPaths)
        let removals = outcome.journal.removals ?? []
        let gone = Set(plan.items.indices.filter { index in
            index < removals.count && (removals[index].trashed != nil || removals[index].removed)
        }.map { plan.items[$0].url })
        selected.subtract(gone)
        // Only the result the removal was planned from (Cancel or a new scan replaces it).
        if let result, generation == started {
            let remaining = result.removing(gone)
            let filtersBefore = shownGeneration
            let shown = await shown(of: remaining)
            if generation == started {
                shownGeneration += 1 // a refresh started from the old result must not overwrite this
                phase = .finished(remaining)
                // A filter, lock or "not duplicates" changed meanwhile: work the groups out again.
                if shownGeneration - 1 == filtersBefore { apply(shown) } else { refreshShown() }
            }
        }
        files.replace(Dictionary(gone.map { ($0.path, FileItem?.none) }) { first, _ in first })
        return outcome
    }

    enum ReportFormat: String, CaseIterable, Identifiable {
        case csv, json
        var id: String { rawValue }
        var title: String { self == .csv ? "CSV (spreadsheets)" : "JSON" }
    }

    /// Saves the groups shown (filter and minimum score applied) with what is kept and chosen.
    /// Keepers are given only for identical groups, the only ones the rules choose in.
    /// The file is built and written off the main thread.
    func exportReport(_ format: ReportFormat, to url: URL) async throws(UserFileError) {
        let groups = visibleGroups
        var keepers: [UUID: URL] = [:]
        for group in groups where group.kind == .identical { keepers[group.id] = keeper(of: group) }
        let report = DuplicateReport(groups: groups, chosen: selected, keepers: keepers)
        let protected = settings.protectedPaths
        try await offMain { () throws(UserFileError) in
            try UserFiles.write(format == .csv ? Data(report.csv().utf8) : report.json(), to: url, protected: protected)
        }
    }
}

extension DuplicatesModel {
    /// Follows a running search: its phase, the progress bar, and the result with the rules applied.
    /// False when a newer search or Cancel took over.
    fileprivate func handle(_ event: DuplicateScanEvent, generation current: Int) async -> Bool {
        guard generation == current else { return false }
        if case let .finished(result) = event {
            let shown = await shown(of: result)
            guard generation == current else { return false }
            apply(shown)
        }
        switch event {
        case .stage(let stage):
            phase = .scanning(stage, nil)
            progress?.stage(stage)
        case .progress(let hashing):
            if case let .scanning(stage, _) = phase { phase = .scanning(stage, hashing) }
            progress?.update(hashing)
        case .finished(let result):
            progress = nil
            phase = .finished(result)
            applyRules(to: nil)
        }
        return true
    }

    nonisolated static func kinds(of group: DuplicateGroup) -> Set<FileKind> {
        Set(group.files.map(FileKind.of))
    }

    nonisolated static func kinds(in groups: [DuplicateGroup]) -> [UUID: Set<FileKind>] {
        Dictionary(groups.map { ($0.id, kinds(of: $0)) }) { first, _ in first }
    }
}
