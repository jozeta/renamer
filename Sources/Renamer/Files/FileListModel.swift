import Foundation
import Observation
import FileCore

/// The files the user has added: scanning, deduplication and the running totals for the status bar.
/// Lives on the main actor; the scanning itself runs in FileCore off the main thread.
@MainActor
@Observable
final class FileListModel {
    enum State: Equatable {
        case idle
        case scanning(ScanProgress)
        case finished(ScanProgress)
    }

    private(set) var items: [FileItem] = []
    private(set) var issues: [ScanIssue] = []
    private(set) var state: State = .idle
    private(set) var totalSize: Int64 = 0
    /// Bumped whenever `items` changes, so the rename preview knows to recompute.
    private(set) var revision = 0

    var isScanning: Bool {
        if case .scanning = state { return true }
        return false
    }

    private var known = Set<URL>()
    /// The roots of the scan in progress.
    private var activeRoots: [URL] = []
    private var scanTask: Task<Void, Never>?
    /// Bumped on cancel and clear, so events from a stopped scan are ignored.
    private var generation = 0

    /// Adds files and folders. Folders are scanned with `options`; already listed items are skipped.
    /// Adding while a scan runs restarts it over the earlier roots and the new ones; items already
    /// listed are skipped, so nothing the earlier scan found is lost or listed twice.
    func add(_ urls: [URL], options: ScanOptions) {
        guard !urls.isEmpty else { return }
        let roots = isScanning ? activeRoots + urls.filter { !activeRoots.contains($0) } : urls
        activeRoots = roots
        scanTask?.cancel()
        generation += 1
        let current = generation
        var progress = ScanProgress()
        state = .scanning(progress)

        scanTask = Task { [weak self] in
            for await event in Scanner(options: options).scan(roots) {
                guard let self, self.generation == current else { return }
                switch event {
                case .items(let batch):
                    self.append(batch)
                case .issue(let issue):
                    // A restarted scan meets the same problems again; list each once.
                    if !self.issues.contains(issue) { self.issues.append(issue) }
                case .progress(let update):
                    progress = update
                    self.state = .scanning(progress)
                case .finished(let final):
                    self.state = .finished(final)
                    self.activeRoots = []
                }
            }
        }
    }

    func cancel() {
        guard isScanning else { return }
        scanTask?.cancel()
        scanTask = nil
        generation += 1
        activeRoots = []
        state = .finished(currentProgress)
    }

    func remove(_ ids: Set<URL>) {
        items.removeAll { ids.contains($0.id) }
        known.subtract(ids)
        totalSize = items.reduce(0) { $0 + $1.size }
        revision += 1
    }

    /// Puts renamed items in place of the old ones (keyed by the old path, as the history stores it),
    /// keeping their order. An old item with no replacement (unreadable after the move) is removed.
    func replace(_ moved: [String: FileItem?]) {
        guard !moved.isEmpty else { return }
        let affected = items.filter { moved[$0.url.path] != nil }
        // Forget every old URL first: in a swap, one item's new URL is another's old one.
        known.subtract(affected.map(\.id))
        items = items.compactMap { item in
            guard let replacement = moved[item.url.path] else { return item }
            guard let replacement, known.insert(replacement.id).inserted else { return nil }
            return replacement
        }
        totalSize = items.reduce(0) { $0 + $1.size }
        revision += 1
    }

    func clear() {
        scanTask?.cancel()
        scanTask = nil
        generation += 1
        items = []
        issues = []
        known = []
        activeRoots = []
        totalSize = 0
        state = .idle
        revision += 1
    }

    private var currentProgress: ScanProgress {
        switch state {
        case .idle: ScanProgress()
        case .scanning(let progress), .finished(let progress): progress
        }
    }

    private func append(_ batch: [FileItem]) {
        let fresh = batch.filter { known.insert($0.id).inserted }
        items.append(contentsOf: fresh)
        totalSize += fresh.reduce(0) { $0 + $1.size }
        if !fresh.isEmpty { revision += 1 }
    }
}
