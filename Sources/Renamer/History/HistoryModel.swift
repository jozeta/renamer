import Foundation
import Observation
import FileCore
import History

/// The History section and crash recovery. Owns the one executor, so renames and undos never overlap.
@MainActor
@Observable
final class HistoryModel {
    let store: HistoryStore
    let executor: RenameExecutor
    private let files: FileListModel

    private(set) var journals: [Journal] = []
    /// Operations the app was in the middle of when it stopped.
    private(set) var unfinished: [Journal] = []
    /// History files that could not be read.
    private(set) var unreadableCount = 0
    private(set) var isWorking = false
    private var generation = 0
    /// Journals started after this are this session's own: still running or about to finish, not interrupted.
    /// Whole milliseconds, like the journal's dates: a rename started in the same millisecond as launch
    /// must not read back as one from before it.
    private let launched = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded(.down) / 1000)

    init(store: HistoryStore, files: FileListModel) {
        self.store = store
        self.files = files
        executor = RenameExecutor(writer: JournalWriter(directory: store.directory))
    }

    private var writer: JournalWriter { JournalWriter(directory: store.directory) }

    /// Reads the history from disk off the main thread. A slower, older read never overwrites a newer one.
    func reload() async {
        generation += 1
        let current = generation
        let store = store
        let (all, problems) = await Task.detached(priority: .userInitiated) {
            let loaded = store.load()
            return (loaded.journals, loaded.problems.count)
        }.value
        guard current == generation else { return }
        // Trash journals learn which files came back, also from a restore that stopped half way.
        let restores = all.filter { $0.kind == .restore }
        journals = restores.isEmpty ? all : all.map { $0.mergingRestores(restores) }
        unfinished = all.filter { $0.state == .running && !$0.kind.isRemoval && $0.created < launched }
        unreadableCount = problems
    }

    /// Removes finished operations older than `days`, then reloads.
    func prune(olderThan days: Int) async {
        let store = store
        await Task.detached(priority: .utility) { store.prune(olderThan: days) }.value
        await reload()
    }

    /// What undoing would do now, item by item, with the reason for any item that can't go back.
    /// Checked off the main thread (it looks at every item on disk).
    func undoPlan(for journal: Journal) async -> UndoRequest {
        let items = await Task.detached(priority: .userInitiated) { Undo.plan(journal) }.value
        return UndoRequest(journal: journal, items: items)
    }

    /// A finished operation that has not been undone yet, or a failed one with items left at their
    /// new names. An undo can itself be undone (a redo).
    func canUndo(_ journal: Journal) -> Bool {
        let movable = journal.state == .done ? !journal.entries.isEmpty
            : journal.state == .failed && !journal.completedPhase2.isEmpty
        return movable && !isUndone(journal)
    }

    func isUndone(_ journal: Journal) -> Bool {
        if journal.kind == .trash { return journal.restoredCount > 0 }
        return journals.contains { $0.undoOf == journal.id && $0.state == .done }
    }

    /// Cut off in an earlier session (a crash, a power cut): it will never finish by itself.
    func isInterrupted(_ journal: Journal) -> Bool {
        journal.state == .running && journal.created < launched
    }

    /// The newest rename that can still be undone (for Undo Last Rename).
    var lastUndoableRename: Journal? {
        journals.first { $0.kind == .rename && canUndo($0) }
    }

    /// Moves back exactly the items the user confirmed, journaled like any rename. If one of them
    /// can't move any more, the whole undo is rolled back and reported.
    func undo(_ request: UndoRequest) async -> RenameOutcome {
        isWorking = true
        defer { isWorking = false }
        let outcome = await executor.undo(request.items, of: request.journal)
        await apply(outcome.journal)
        return outcome
    }

    /// Moves files to the Trash (or deletes them for good), journaled, then reloads the history.
    func remove(_ items: [FileItem], permanently: Bool, protected: ProtectedPaths) async -> RemovalOutcome {
        isWorking = true
        defer { isWorking = false }
        let removals = RemovalExecutor(writer: writer, operations: FileOperations(protected: protected))
        let outcome = permanently ? await removals.deletePermanently(items) : await removals.trash(items)
        await reload()
        return outcome
    }

    /// A trash operation with files still in the Trash that haven't been put back.
    func canRestore(_ journal: Journal) -> Bool {
        journal.kind == .trash && (journal.removals ?? []).contains { $0.trashed != nil && !$0.restored }
    }

    /// What restoring would do now, file by file. Checked off the main thread.
    func restorePlan(for journal: Journal) async -> RestoreRequest {
        let items = await Task.detached(priority: .userInitiated) { Restore.plan(journal) }.value
        return RestoreRequest(journal: journal, items: items)
    }

    /// Puts back exactly the files the user confirmed; never replaces anything.
    func restore(_ request: RestoreRequest, protected: ProtectedPaths) async -> RemovalOutcome {
        isWorking = true
        defer { isWorking = false }
        let removals = RemovalExecutor(writer: writer, operations: FileOperations(protected: protected))
        let outcome = await removals.restore(request.items, of: request.journal)
        await reload()
        return outcome
    }

    /// After a crash: every file back to its original name.
    func rollBack(_ journal: Journal) async -> Journal {
        await recover(journal) { Recovery.rollBack($0, writer: $1) }
    }

    /// After a crash: complete the rename.
    func finish(_ journal: Journal) async -> Journal {
        await recover(journal) { Recovery.finish($0, writer: $1) }
    }

    /// Updates the file list to where the journal says each file is now, then reloads the history.
    func apply(_ journal: Journal) async {
        files.replace(await MovedItems.load(journal))
        await reload()
    }

    private func recover(_ journal: Journal,
                         _ action: @escaping @Sendable (Journal, JournalWriter) -> Journal) async -> Journal {
        isWorking = true
        defer { isWorking = false }
        let writer = writer
        let result = await Task.detached(priority: .userInitiated) { action(journal, writer) }.value
        await apply(result)
        return result
    }
}

/// Reads the moved items again at their new paths, keyed by the path they had before.
enum MovedItems {
    static func load(_ journal: Journal) async -> [String: FileItem?] {
        await Task.detached(priority: .userInitiated) {
            var moved: [String: FileItem?] = [:]
            for index in journal.entries.indices {
                let entry = journal.entries[index]
                let now = journal.currentPath(of: index)
                guard now != entry.original else { continue }
                moved[entry.original] = .some(try? FileItem.load(URL(fileURLWithPath: now)))
            }
            return moved
        }.value
    }
}

/// An undo as shown to the user for confirmation.
struct UndoRequest: Identifiable {
    let journal: Journal
    let items: [UndoItem]
    var id: UUID { journal.id }
}

/// A restore as shown to the user for confirmation.
struct RestoreRequest: Identifiable {
    let journal: Journal
    let items: [RestoreItem]
    var id: UUID { journal.id }
}
