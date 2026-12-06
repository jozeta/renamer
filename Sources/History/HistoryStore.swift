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

    /// Renames that started and never finished: the app stopped in the middle.
    public func unfinished() -> [Journal] {
        all().filter(\.needsRecovery)
    }

    /// Deletes finished journals older than `days`. Unfinished renames (recovery needs them) and failed
    /// renames and undos (they say where stuck items are; an undo may not have reached one left at a
    /// temporary name) are kept whatever their age, with their whole undo chain both ways: the undos of
    /// a kept journal (or it would look not undone, and undoable, again) and the operation a kept undo
    /// undid (only it records the original names). Removals and restores are never recovered, and a
    /// failed one left nothing stuck, so they age out.
    public func prune(olderThan days: Int, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let journals = all()
        let ids = Set(journals.map(\.id))
        var linked: [UUID: [UUID]] = [:] // both ways along undoOf
        for journal in journals {
            guard let undone = journal.undoOf, ids.contains(undone) else { continue }
            linked[undone, default: []].append(journal.id)
            linked[journal.id, default: []].append(undone)
        }
        var kept = Set(journals.filter { $0.needsRecovery || $0.needsAttention }.map(\.id))
        var work = Array(kept)
        while let id = work.popLast() {
            for next in linked[id] ?? [] where kept.insert(next).inserted { work.append(next) }
        }
        for journal in journals where journal.created < cutoff && !kept.contains(journal.id) {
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
    /// The item at `current` when the plan was made; the undo moves only that item.
    public let identity: FileIdentity?

    public init(current: String, restoreTo: String, problem: String?, identity: FileIdentity? = nil) {
        self.current = current
        self.restoreTo = restoreTo
        self.problem = problem
        self.identity = identity
    }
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
            if let recorded = entry.identity, !recorded.isSameItem(currentID) {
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
                     problem: problems[index], identity: currentIDs[index])
        }
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}

public extension RenameExecutor {
    /// Moves the items without problems back, through the same journaled two-phase path. All or
    /// nothing: if an item is no longer the one planned (gone, replaced or saved over since), nothing
    /// moves and that item is reported.
    func undo(_ items: [UndoItem], of journal: Journal) -> RenameOutcome {
        let id = UUID()
        var changed: [JournalFailure] = []
        let movable = items.filter { $0.problem == nil }
        for item in movable {
            guard let planned = item.identity, !planned.isSameItem(FileIdentity.of(item.current)) else { continue }
            let name = (item.current as NSString).lastPathComponent
            changed.append(JournalFailure(path: item.current,
                                          message: "“\(name)” is gone or changed since the undo was planned."))
        }
        // Nothing has moved yet; stop here, so the undo never does only part of what was confirmed.
        guard changed.isEmpty else {
            return RenameOutcome(journal: Journal(id: id, kind: .undo, undoOf: journal.id, entries: []),
                                 renamed: 0, failures: changed)
        }
        let entries = movable.enumerated().map { index, item in
            let folder = (item.current as NSString).deletingLastPathComponent
            return RenameEntry(original: item.current,
                               temporary: folder + "/.renamer-\(id.uuidString.prefix(8))-\(index)",
                               final: item.restoreTo, identity: item.identity)
        }
        return run(Journal(id: id, kind: .undo, undoOf: journal.id, entries: entries))
    }
}
