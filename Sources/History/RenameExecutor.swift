import Foundation
import FileCore
import RenameEngine

/// Moves one item. Returns nil on success, otherwise a message. Never replaces an existing item.
public protocol Mover: Sendable {
    func move(_ source: String, _ target: String) -> String?
}

/// The real file system: an atomic rename that fails instead of overwriting.
public struct SystemMover: Mover {
    public init() {}

    public func move(_ source: String, _ target: String) -> String? {
        guard renamex_np(source, target, UInt32(RENAME_EXCL)) != 0 else { return nil }
        let code = errno
        if code == EEXIST { return "“\((target as NSString).lastPathComponent)” already exists." }
        if code == ENOENT { return "“\((source as NSString).lastPathComponent)” no longer exists." }
        return String(cString: strerror(code))
    }
}

public struct RenameOutcome: Sendable {
    public let journal: Journal
    /// How many files have their new name now.
    public let renamed: Int
    public let failures: [JournalFailure]

    public init(journal: Journal, renamed: Int, failures: [JournalFailure]) {
        self.journal = journal
        self.renamed = renamed
        self.failures = failures
    }

    static let empty = RenameOutcome(journal: Journal(kind: .rename, entries: []), renamed: 0, failures: [])
}

/// Runs renames in two phases: every file first moves to a unique temporary name in its own folder,
/// then each moves to its final name. Swaps, cycles and case-only changes need no special cases.
/// If any move fails, every completed move is reversed. Each step is journaled before the next.
public actor RenameExecutor {
    private let writer: JournalWriter
    private let mover: any Mover

    public init(writer: JournalWriter, mover: any Mover = SystemMover()) {
        self.writer = writer
        self.mover = mover
    }

    /// Renames the proposals whose status is `.ok`; the rest are left alone.
    public func execute(_ proposals: [RenameProposal], kind: Journal.Kind = .rename, undoOf: UUID? = nil) -> RenameOutcome {
        let changes = proposals.filter { $0.status == .ok }
        let id = UUID()
        let entries = changes.enumerated().map { index, proposal in
            let folder = proposal.item.url.deletingLastPathComponent().path
            let base = folder.hasSuffix("/") ? folder : folder + "/"
            // The stored name, not the URL's spelling of it, so recovery can find the item by name.
            return RenameEntry(original: base + proposal.item.name,
                               temporary: base + ".renamer-\(id.uuidString.prefix(8))-\(index)",
                               final: base + proposal.newName)
        }
        return run(Journal(id: id, kind: kind, undoOf: undoOf, entries: entries))
    }

    /// Runs an already planned journal (used by undo).
    func run(_ start: Journal) -> RenameOutcome {
        var journal = start
        guard !journal.entries.isEmpty else { return .empty }
        // Recorded before anything moves, so recovery and undo can tell this item from another with its name.
        for index in journal.entries.indices where journal.entries[index].identity == nil {
            journal.entries[index].identity = FileIdentity.of(journal.entries[index].original)
        }
        do {
            try writer.write(journal)
        } catch {
            let message = "The history could not be written, so nothing was renamed: \(error.localizedDescription)"
            return RenameOutcome(journal: journal, renamed: 0,
                                 failures: [JournalFailure(path: writer.directory.path, message: message)])
        }

        for phase in [1, 2] {
            for index in journal.entries.indices {
                let entry = journal.entries[index]
                let (source, target) = phase == 1 ? (entry.original, entry.temporary) : (entry.temporary, entry.final)
                if let message = mover.move(source, target) {
                    let failedPath = phase == 1 ? entry.original : entry.final
                    journal.failures.append(JournalFailure(path: failedPath, message: message))
                    rollBack(&journal)
                    return finish(journal, renamed: 0)
                }
                if phase == 1 { journal.completedPhase1.insert(index) } else { journal.completedPhase2.insert(index) }
                do {
                    try writer.recordProgress(journal.id, phase: phase, index: index)
                } catch {
                    // Without a record of progress a crash could not be recovered, so stop and undo.
                    let message = "The history could not be updated: \(error.localizedDescription)"
                    journal.failures.append(JournalFailure(path: entry.original, message: message))
                    rollBack(&journal)
                    return finish(journal, renamed: 0)
                }
            }
        }
        journal.state = .done
        return finish(journal, renamed: journal.entries.count)
    }

    func rollBack(_ journal: inout Journal) {
        Recovery.reverseCompletedMoves(&journal, mover: mover, writer: writer)
    }

    private func finish(_ journal: Journal, renamed: Int) -> RenameOutcome {
        var final = journal
        final.finished = Date()
        try? writer.write(final)
        writer.close(final.id)
        return RenameOutcome(journal: final, renamed: renamed, failures: final.failures)
    }
}
