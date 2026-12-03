import Foundation

/// The operation history on disk: one journal per operation.
public final class HistoryStore: Sendable {
    public let directory: URL

    public init(directory: URL = HistoryStore.defaultDirectory) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("renamer/history", isDirectory: true)
    }

    /// Every journal, newest first, and the history files that could not be read.
    public func load() -> (journals: [Journal], problems: [URL]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var journals: [Journal] = []
        var problems: [URL] = []
        for file in files where file.pathExtension == "json" && !file.lastPathComponent.hasPrefix(".") {
            do {
                journals.append(try JournalReader.load(url: file))
            } catch {
                problems.append(file)
            }
        }
        let sorted = journals.sorted {
            $0.created != $1.created ? $0.created > $1.created : $0.id.uuidString > $1.id.uuidString
        }
        return (sorted, problems)
    }

    /// Every readable journal, newest first.
    public func all() -> [Journal] { load().journals }

    /// Operations that started and never finished: the app stopped in the middle.
    public func unfinished() -> [Journal] {
        all().filter { $0.state == .running }
    }

    /// Deletes finished journals older than `days`. Unfinished ones, and failed ones (they say where
    /// stuck items are), are kept whatever their age.
    public func prune(olderThan days: Int, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        for journal in all() where journal.state != .running && journal.state != .failed && journal.created < cutoff {
            try? FileManager.default.removeItem(at: JournalReader.journalURL(id: journal.id, in: directory))
            try? FileManager.default.removeItem(at: JournalReader.progressURL(id: journal.id, in: directory))
        }
    }
}

/// One file an undo would move back, or why it can't.
public struct UndoItem: Sendable, Equatable {
    public let current: String
    public let restoreTo: String
    public let problem: String?
}

public enum Undo {
    /// What undoing a finished rename would do, checked against the disk now.
    public static func plan(_ journal: Journal) -> [UndoItem] {
        let indices = journal.entries.indices.filter { journal.state == .done || journal.completedPhase2.contains($0) }
        var problems: [Int: String] = [:]
        var currentIDs: [Int: FileIdentity] = [:]
        for index in indices {
            let entry = journal.entries[index]
            guard let currentID = FileIdentity.of(entry.final) else {
                problems[index] = "“\(name(entry.final))” is no longer there."
                continue
            }
            if let recorded = entry.identity, recorded != currentID {
                problems[index] = "“\(name(entry.final))” is a different item now (replaced or saved over since the rename)."
                continue
            }
            currentIDs[index] = currentID
        }
        // A name held by an item this undo moves away is free once it runs (swaps, cycles). An item that
        // can't move keeps its name, which can block another, so check again until nothing changes.
        var blockedSomething = true
        while blockedSomething {
            blockedSomething = false
            let moving = Set(indices.filter { problems[$0] == nil }.compactMap { currentIDs[$0] })
            for index in indices where problems[index] == nil {
                let restoreTo = journal.entries[index].original
                if let takenID = FileIdentity.of(restoreTo), takenID != currentIDs[index], !moving.contains(takenID) {
                    problems[index] = "Another item is now called “\(name(restoreTo))”."
                    blockedSomething = true
                }
            }
        }
        return indices.map { index in
            UndoItem(current: journal.entries[index].final, restoreTo: journal.entries[index].original,
                     problem: problems[index])
        }
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}

public extension RenameExecutor {
    /// Moves the items without problems back, through the same journaled two-phase path.
    func undo(_ items: [UndoItem], of journal: Journal) -> RenameOutcome {
        let id = UUID()
        let entries = items.filter { $0.problem == nil }.enumerated().map { index, item in
            let folder = (item.current as NSString).deletingLastPathComponent
            return RenameEntry(original: item.current,
                               temporary: folder + "/.renamer-\(id.uuidString.prefix(8))-\(index)",
                               final: item.restoreTo)
        }
        return run(Journal(id: id, kind: .undo, undoOf: journal.id, entries: entries))
    }
}
