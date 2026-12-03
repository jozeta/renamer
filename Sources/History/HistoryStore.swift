import Foundation

/// The operation history on disk: one journal per operation.
public final class HistoryStore: @unchecked Sendable {
    public let directory: URL
    /// Files that could not be read the last time `all()` ran.
    public private(set) var problems: [URL] = []

    public init(directory: URL = HistoryStore.defaultDirectory) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("renamer/history", isDirectory: true)
    }

    /// Every journal, newest first. Unreadable files are skipped and listed in `problems`.
    public func all() -> [Journal] {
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
        self.problems = problems
        return journals.sorted { $0.created != $1.created ? $0.created > $1.created : $0.id.uuidString > $1.id.uuidString }
    }

    /// Operations that started and never finished: the app stopped in the middle.
    public func unfinished() -> [Journal] {
        all().filter { $0.state == .running }
    }

    /// Deletes finished journals older than `days`. Unfinished ones are kept, whatever their age.
    public func prune(olderThan days: Int, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        for journal in all() where journal.state != .running && journal.created < cutoff {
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
        // Items this undo moves away: a name one of them holds now is free once the undo runs (swaps, cycles).
        let movingIDs = Set(indices.compactMap { identity(journal.entries[$0].final) })
        return indices.map { index in
            let entry = journal.entries[index]
            let current = entry.final
            let restoreTo = entry.original
            guard let currentID = identity(current) else {
                return UndoItem(current: current, restoreTo: restoreTo,
                                problem: "“\(name(current))” is no longer there.")
            }
            if let takenID = identity(restoreTo), takenID != currentID, !movingIDs.contains(takenID) {
                return UndoItem(current: current, restoreTo: restoreTo,
                                problem: "Another item is now called “\(name(restoreTo))”.")
            }
            return UndoItem(current: current, restoreTo: restoreTo, problem: nil)
        }
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    /// (device, inode) without following a final symlink; nil when nothing is there.
    private static func identity(_ path: String) -> [UInt64]? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return [UInt64(info.st_dev), UInt64(info.st_ino)]
    }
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
