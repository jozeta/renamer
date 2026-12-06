import Foundation
import FileCore

/// What a removal or restore did.
public struct RemovalOutcome: Sendable {
    public let journal: Journal
    /// Files trashed, deleted or restored.
    public let done: Int
    public let failures: [JournalFailure]
    /// Bytes no longer in their folders (at most; APFS clones share storage). 0 for a restore.
    public let freed: Int64
    /// Set when the history couldn't be saved at the end: the files were handled, but History may
    /// not show it. Not a failure of any file.
    public var historyWarning: String?
}

/// One file a restore would put back, checked against the disk now.
public struct RestoreItem: Sendable, Equatable {
    /// Its index in the trash journal's removals.
    public let index: Int
    public let original: String
    public let trashed: String
    public let identity: FileIdentity?
    public let problem: String?

    public init(index: Int, original: String, trashed: String, identity: FileIdentity? = nil, problem: String?) {
        self.index = index
        self.original = original
        self.trashed = trashed
        self.identity = identity
        self.problem = problem
    }
}

public enum Restore {
    /// The trashed files not yet put back, each with the reason it can't be, if any.
    public static func plan(_ journal: Journal) -> [RestoreItem] {
        guard journal.kind == .trash, let removals = journal.removals else { return [] }
        return removals.indices.compactMap { index in
            let entry = removals[index]
            guard let trashed = entry.trashed, !entry.restored else { return nil }
            let name = (entry.original as NSString).lastPathComponent
            var problem: String?
            if let now = FileIdentity.of(trashed) {
                if let planned = entry.identity, !planned.isSameItem(now) {
                    problem = "The item in the Trash for “\(name)” is a different one now."
                } else if FileIdentity.of(entry.original) != nil {
                    problem = "Another item is now called “\(name)”."
                }
            } else {
                problem = "“\(name)” is no longer in the Trash."
            }
            return RestoreItem(index: index, original: entry.original, trashed: trashed, identity: entry.identity, problem: problem)
        }
    }
}

/// Moves files to the Trash, deletes them, or restores them, one at a time and journaled: the plan
/// is written before the first file goes, and each result is on disk before the next one.
public actor RemovalExecutor {
    private let writer: JournalWriter
    private let operations: FileOperations

    public init(writer: JournalWriter, operations: FileOperations) {
        self.writer = writer
        self.operations = operations
    }

    public func trash(_ items: [FileItem]) async -> RemovalOutcome {
        await remove(items, kind: .trash)
    }

    /// For the separate, confirmed permanent-delete action only.
    public func deletePermanently(_ items: [FileItem]) async -> RemovalOutcome {
        await remove(items, kind: .permanentDelete)
    }

    private func remove(_ items: [FileItem], kind: Journal.Kind) async -> RemovalOutcome {
        let paths = items.map { item -> String in
            let folder = item.url.deletingLastPathComponent().path
            return (folder.hasSuffix("/") ? folder : folder + "/") + item.name // the stored name
        }
        let entries = zip(items, paths).map { item, path in
            RemovalEntry(original: path, size: item.size, identity: item.fileID.flatMap { inode in
                FileIdentity.of(path).map { FileIdentity(device: $0.device, inode: inode) }
            })
        }
        var journal = Journal(kind: kind, removals: entries)
        guard !entries.isEmpty else { return RemovalOutcome(journal: journal, done: 0, failures: [], freed: 0) }
        do {
            try writer.write(journal)
        } catch {
            let message = "The history could not be written, so nothing was removed: \(error.localizedDescription)"
            return RemovalOutcome(journal: journal, done: 0,
                                  failures: [JournalFailure(path: writer.directory.path, message: message)], freed: 0)
        }

        var done = 0, freed: Int64 = 0
        for (index, item) in items.enumerated() {
            let path = paths[index]
            if let change = Self.change(since: item, at: path) {
                journal.failures.append(JournalFailure(path: path, message: change))
                continue
            }
            let trashed: String?
            switch await removeOne(path, kind: kind) {
            case .success(let location): trashed = location
            case .failure(let error):
                journal.failures.append(JournalFailure(path: path, message: error.message))
                continue
            }
            journal.removals?[index].trashed = trashed
            journal.removals?[index].removed = kind == .permanentDelete
            done += 1
            freed += item.size
            do {
                try writer.recordRemoval(journal.id, index: index, trashed: trashed)
            } catch {
                // Without a record, a crash would lose where the next files went: stop here.
                journal.failures += Self.notAttempted(Array(paths[(index + 1)...]))
                break
            }
        }
        return finish(journal, done: done, freed: freed)
    }

    /// What to tell the user when the finished journal couldn't be `saved`, or nil when it was. The
    /// files `handled` are named, since History may not know about them.
    static func historyWarning(saved: Bool, kind: Journal.Kind, handled: [String]) -> String? {
        guard !saved else { return nil }
        let names = handled.prefix(3).map { "“\((($0 as NSString).lastPathComponent))”" }.joined(separator: ", ")
            + (handled.count > 3 ? " and \(handled.count - 3) more" : "")
        let which = handled.isEmpty ? "" : " (\(names))"
        switch kind {
        case .restore: return "The history could not be saved, so History may still show these files\(which) in the Trash."
        case .permanentDelete: return "The history could not be saved, so History may not show that these files\(which) were deleted."
        default: return "The history could not be saved, so History may not show where the files went\(which)."
        }
    }

    /// One failure per file that wasn't tried because the history could not be updated.
    static func notAttempted(_ paths: [String]) -> [JournalFailure] {
        paths.map { path in
            let name = (path as NSString).lastPathComponent
            return JournalFailure(path: path, message: "The history could not be updated, so “\(name)” was left as it is.")
        }
    }

    /// Trashes (returning where it went) or deletes one file.
    private func removeOne(_ path: String, kind: Journal.Kind) async -> Result<String?, FileOperationError> {
        let url = URL(fileURLWithPath: path)
        if kind == .trash { return await operations.trash(url).map { Optional($0.path) } }
        return await operations.deletePermanently(url).map { nil }
    }

    /// Puts trashed files back. Never replaces anything: a name taken since is reported for that file.
    public func restore(_ items: [RestoreItem], of source: Journal) async -> RemovalOutcome {
        let chosen = items.filter { $0.problem == nil }
        let removals = chosen.map { item in
            RemovalEntry(original: item.original, size: source.removals?[item.index].size ?? 0,
                         identity: item.identity, trashed: item.trashed)
        }
        var journal = Journal(kind: .restore, undoOf: source.id, removals: removals)
        guard !chosen.isEmpty else { return RemovalOutcome(journal: journal, done: 0, failures: [], freed: 0) }
        do {
            try writer.write(journal)
        } catch {
            let message = "The history could not be written, so nothing was restored: \(error.localizedDescription)"
            return RemovalOutcome(journal: journal, done: 0,
                                  failures: [JournalFailure(path: writer.directory.path, message: message)], freed: 0)
        }
        var restoredIndices: [Int] = []
        for (position, item) in chosen.enumerated() {
            let name = (item.original as NSString).lastPathComponent
            if let planned = item.identity, !planned.isSameItem(FileIdentity.of(item.trashed)) {
                journal.failures.append(JournalFailure(path: item.original,
                                                       message: "The item in the Trash for “\(name)” is gone or different now."))
                continue
            }
            if case .failure(let error) = await operations.restore(URL(fileURLWithPath: item.trashed), toPath: item.original) {
                journal.failures.append(JournalFailure(path: item.original, message: error.message))
                continue
            }
            journal.removals?[position].restored = true
            restoredIndices.append(item.index)
            // The file is back; if this record fails, the journal written at the end still says so.
            try? writer.recordRestored(journal.id, index: position)
        }
        markRestored(restoredIndices, in: source)
        return finish(journal, done: restoredIndices.count, freed: 0)
    }

    /// Records in the trash journal which of its files are back, so History shows it.
    private func markRestored(_ indices: [Int], in source: Journal) {
        guard !indices.isEmpty else { return }
        var updated = (try? JournalReader.load(id: source.id, from: writer.directory)) ?? source
        for index in indices where updated.removals?.indices.contains(index) == true {
            updated.removals?[index].restored = true
        }
        try? writer.write(updated)
    }

    private func finish(_ journal: Journal, done: Int, freed: Int64) -> RemovalOutcome {
        var final = journal
        // Done when anything was handled (failures are listed); failed when nothing was.
        final.state = done == 0 && !journal.failures.isEmpty ? .failed : .done
        final.finished = Date()
        let saved = (try? writer.write(final)) != nil
        writer.close(final.id)
        return RemovalOutcome(journal: final, done: done, failures: final.failures, freed: freed,
                              historyWarning: Self.historyWarning(saved: saved, kind: final.kind, handled: final.handledPaths))
    }

    /// Why the file at `path` is no longer the one in the summary, or nil when it still is.
    static func change(since item: FileItem, at path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        var info = stat()
        guard lstat(path, &info) == 0 else { return "“\(name)” no longer exists." }
        if let inode = item.fileID, UInt64(info.st_ino) != inode {
            return "“\(name)” is a different file now (replaced since the list was made), so it was left as it is."
        }
        let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
                                                    + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        let sameDate = item.modified.map { abs($0.timeIntervalSince(modified)) < 0.001 } ?? true
        if Int64(info.st_size) != item.size || !sameDate {
            return "“\(name)” has changed since the list was made, so it was left as it is."
        }
        return nil
    }
}
