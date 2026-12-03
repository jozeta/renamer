import Foundation

/// Puts files right after a rename stopped in the middle (the app quit or crashed). Works from what
/// the journal and its progress file say: where each file is now, and where it should go.
public enum Recovery {
    /// Moves every file back to its original name.
    public static func rollBack(_ start: Journal, writer: JournalWriter, mover: any Mover = SystemMover()) -> Journal {
        var journal = reconciled(start)
        reverseCompletedMoves(&journal, mover: mover, writer: writer)
        return save(journal, writer: writer)
    }

    /// Completes the rename: every file ends up at its new name.
    public static func finish(_ start: Journal, writer: JournalWriter, mover: any Mover = SystemMover()) -> Journal {
        var journal = reconciled(start)
        for phase in [1, 2] {
            for index in journal.entries.indices {
                let entry = journal.entries[index]
                let done = phase == 1 ? journal.completedPhase1.contains(index) || journal.completedPhase2.contains(index)
                                      : journal.completedPhase2.contains(index)
                if done { continue }
                let (source, target) = phase == 1 ? (entry.original, entry.temporary) : (entry.temporary, entry.final)
                if let message = mover.move(source, target) {
                    journal.failures.append(JournalFailure(path: source, message: message))
                    // Finishing failed part-way: go back to the originals instead, so nothing is left half done.
                    reverseCompletedMoves(&journal, mover: mover, writer: writer)
                    return save(journal, writer: writer)
                }
                if phase == 1 { journal.completedPhase1.insert(index) } else { journal.completedPhase2.insert(index) }
                try? writer.recordProgress(journal.id, phase: phase, index: index)
            }
        }
        journal.state = .done
        return save(journal, writer: writer)
    }

    /// The journal with its progress corrected from the disk. A crash between a move and its progress
    /// line leaves the progress file one move behind; each item's identity says where it really is.
    /// Items that are nowhere to be found keep what the progress file says.
    static func reconciled(_ start: Journal) -> Journal {
        var journal = start
        for (index, entry) in journal.entries.enumerated() {
            guard let identity = entry.identity else { continue }
            if identity.isAt(entry.temporary) {
                journal.completedPhase1.insert(index)
                journal.completedPhase2.remove(index)
            } else if identity.isAt(entry.final) {
                journal.completedPhase1.insert(index)
                journal.completedPhase2.insert(index)
            } else if identity.isAt(entry.original) {
                journal.completedPhase1.remove(index)
                journal.completedPhase2.remove(index)
            }
        }
        return journal
    }

    /// Reverses every completed move, newest first. Moves that can't be reversed are recorded and
    /// leave the journal `.failed`, with each stuck file's current path in `failures`.
    static func reverseCompletedMoves(_ journal: inout Journal, mover: any Mover, writer: JournalWriter) {
        var stuck = false
        for index in journal.entries.indices.reversed() where journal.completedPhase2.contains(index) {
            let entry = journal.entries[index]
            if let message = mover.move(entry.final, entry.temporary) {
                journal.failures.append(JournalFailure(path: entry.final, message: "Could not be put back: \(message)"))
                stuck = true
            } else {
                journal.completedPhase2.remove(index)
                try? writer.recordProgress(journal.id, phase: -2, index: index)
            }
        }
        for index in journal.entries.indices.reversed()
        where journal.completedPhase1.contains(index) && !journal.completedPhase2.contains(index) {
            let entry = journal.entries[index]
            if let message = mover.move(entry.temporary, entry.original) {
                journal.failures.append(JournalFailure(path: entry.temporary, message: "Could not be put back: \(message)"))
                stuck = true
            } else {
                journal.completedPhase1.remove(index)
                try? writer.recordProgress(journal.id, phase: -1, index: index)
            }
        }
        journal.state = stuck ? .failed : .rolledBack
    }

    private static func save(_ journal: Journal, writer: JournalWriter) -> Journal {
        var final = journal
        final.finished = Date()
        try? writer.write(final)
        writer.close(final.id)
        return final
    }
}
