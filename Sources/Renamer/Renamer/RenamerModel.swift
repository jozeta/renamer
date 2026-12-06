import Foundation
import Observation
import FileCore
import RenameEngine
import History

/// The live rename preview: runs the pipeline over the file list off the main thread whenever the
/// pipeline, the files or the settings change, and carries out the rename.
@MainActor
@Observable
final class RenamerModel {
    struct Counts: Equatable {
        var changed = 0
        var unchanged = 0
        var errors = 0
        var warnings = 0
    }

    /// What a rename would do: the changes, and the rows left out with their reason.
    struct Plan: Equatable {
        var changes: [RenameProposal] = []
        var skipped: [RenameProposal] = []
    }

    private let files: FileListModel
    let settings: AppSettings
    private let history: HistoryModel

    var pipeline: Pipeline {
        didSet {
            guard pipeline != oldValue else { return }
            settings.pipeline = pipeline
            schedule(after: .milliseconds(150))
        }
    }

    private(set) var proposals: [RenameProposal] = [] {
        didSet {
            proposalByID = Dictionary(proposals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            previewRevision += 1
        }
    }
    /// Changes whenever the preview does (cheaper to watch than the proposals themselves).
    private(set) var previewRevision = 0
    /// The preview row for each listed item.
    private(set) var proposalByID: [URL: RenameProposal] = [:]
    private(set) var counts = Counts()
    private(set) var isComputing = false
    private(set) var isRenaming = false
    /// Where random values come from in this session: previews keep the same random names until
    /// the user asks for new ones.
    private(set) var seed = UInt64.random(in: .min ... .max)

    var canRename: Bool { counts.changed > 0 && !isRenaming }

    /// Pipeline output before validation, kept to re-check a selection on its own.
    private var unvalidated: [RenameProposal] = []
    private var task: Task<Void, Never>?
    /// The computation in flight. A new request cancels it (the pipeline stops between files and
    /// inside a long regex search) and waits for it to end, so two never run side by side.
    private var computing: Task<([RenameProposal], [RenameProposal]), Never>?
    /// How many previews are computing at once (for tests: never more than one).
    let previewGauge = ConcurrencyGauge()
    private var generation = 0
    @ObservationIgnored private let metadata = ImageMetadataCache()

    init(files: FileListModel, settings: AppSettings, history: HistoryModel) {
        self.files = files
        self.settings = settings
        self.history = history
        pipeline = settings.pipeline ?? Pipeline(sort: settings.defaultSort)
        schedule(after: .zero)
    }

    /// New values for random steps (random case, numbers, letters, GUIDs).
    func newRandomValues() {
        seed = .random(in: .min ... .max)
        inputsChanged()
    }

    /// The file list or a setting changed.
    func inputsChanged() {
        schedule(after: .milliseconds(50))
    }

    /// Waits until the preview matches the current pipeline and files.
    func settle() async {
        while let current = task {
            await current.value
            if task == current { return }
        }
    }

    /// The changes a rename would make, checked as a batch of their own when only some rows are selected.
    func plan(selectedOnly selection: Set<URL>?) async -> Plan {
        await settle()
        guard let selection else {
            return Plan(changes: proposals.filter { $0.status == .ok },
                        skipped: proposals.filter { if case .error = $0.status { true } else { false } })
        }
        // Rows outside the selection keep their names, so they count as names already taken.
        let subset = unvalidated.map { proposal in
            selection.contains(proposal.id) ? proposal
                : RenameProposal(item: proposal.item, newName: proposal.item.name, status: .unchanged)
        }
        let protected = settings.protectedPaths
        let collisions = pipeline.collisions
        let validated = await Task.detached(priority: .userInitiated) {
            Validator.validate(subset, protected: protected, collisions: collisions)
        }.value.filter { selection.contains($0.id) }
        return Plan(changes: validated.filter { $0.status == .ok },
                    skipped: validated.filter { if case .error = $0.status { true } else { false } })
    }

    /// Renames the changeable rows (all, or the selected ones) and updates the list and the history.
    func rename(selectedOnly selection: Set<URL>?) async -> RenameOutcome {
        await rename(await plan(selectedOnly: selection))
    }

    /// Renames exactly the changes the user confirmed, nothing that appeared since.
    func rename(_ plan: Plan) async -> RenameOutcome {
        isRenaming = true
        defer { isRenaming = false }
        let outcome = await history.executor.execute(plan.changes)
        metadata.forget(plan.changes.map(\.item.url))
        await history.apply(outcome.journal)
        schedule(after: .zero)
        return outcome
    }

    // MARK: Computing

    private struct Inputs: Sendable {
        let pipeline: Pipeline
        let items: [FileItem]
        let context: RenameContext
        let protected: ProtectedPaths
    }

    private func schedule(after delay: Duration) {
        task?.cancel()
        computing?.cancel() // its result would be thrown away
        generation += 1
        let current = generation
        let cache = metadata
        let inputs = Inputs(pipeline: pipeline, items: files.items,
                            context: RenameContext(extensionPolicy: settings.extensionPolicy,
                                                   counterPadding: settings.numberPadding,
                                                   defaultDateFormat: settings.dateFormat, seed: seed,
                                                   imageMetadata: { cache.read($0) }),
                            protected: settings.protectedPaths)
        isComputing = true
        task = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                if Task.isCancelled { return }
            }
            // One computation at a time; only the newest request runs once it is done.
            // The waiter clears a finished computation itself: awaiting a finished task doesn't give
            // up the main actor, so waiting for its owner to clear it would spin forever.
            while let inFlight = self?.computing {
                _ = await inFlight.value
                if self?.computing == inFlight { self?.computing = nil }
            }
            guard let self, !Task.isCancelled, self.generation == current else { return }
            let gauge = previewGauge
            let work = Task.detached(priority: .userInitiated) {
                gauge.enter()
                defer { gauge.leave() }
                let raw = PipelineEngine.apply(inputs.pipeline, to: inputs.items, context: inputs.context)
                if Task.isCancelled { return (raw, raw) }
                return (raw, Validator.validate(raw, protected: inputs.protected, collisions: inputs.pipeline.collisions))
            }
            computing = work
            let (raw, validated) = await work.value
            if computing == work { computing = nil }
            guard generation == current else { return }
            self.unvalidated = raw
            self.proposals = validated
            self.counts = Self.count(validated)
            self.isComputing = false
        }
    }

    private static func count(_ proposals: [RenameProposal]) -> Counts {
        var counts = Counts()
        for proposal in proposals {
            switch proposal.status {
            case .ok: counts.changed += 1
            case .unchanged: counts.unchanged += 1
            case .error: counts.errors += 1
            }
            if !proposal.warnings.isEmpty { counts.warnings += 1 }
        }
        return counts
    }
}

/// Image metadata read once per file while the preview is recomputed on every keystroke.
final class ImageMetadataCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [URL: ImageMetadata?] = [:]

    func read(_ url: URL) -> ImageMetadata? {
        lock.lock()
        if let cached = values[url] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let loaded = ImageMetadataReader.read(url)
        lock.lock()
        values[url] = .some(loaded)
        lock.unlock()
        return loaded
    }

    func forget(_ urls: [URL]) {
        lock.lock()
        for url in urls { values.removeValue(forKey: url) }
        lock.unlock()
    }
}

/// Counts how many pieces of work run at the same time, and the most there have been.
final class ConcurrencyGauge: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    private var most = 0

    var highest: Int { lock.withLock { most } }

    func enter() {
        lock.withLock {
            running += 1
            most = max(most, running)
        }
    }

    func leave() { lock.withLock { running -= 1 } }
}
