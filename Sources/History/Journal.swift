import Foundation

/// Which item on disk a path refers to: renaming keeps it, a different file with the same name has
/// another one.
public struct FileIdentity: Codable, Sendable, Hashable {
    public let device: UInt64
    public let inode: UInt64

    public init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    /// The identity of what is at `path` (a final symlink is not followed), or nil when nothing is there.
    public static func of(_ path: String) -> FileIdentity? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
    }

    /// Whether `other`, found at the path where this item was recorded, is the same item. Only the inode
    /// counts: a volume mounted again can get another device number, and the path already fixes the volume.
    public func isSameItem(_ other: FileIdentity?) -> Bool { other?.inode == inode }

    /// Whether this item is at `path` under exactly that name. On volumes that ignore case or Unicode
    /// form, "a.txt" also finds "A.txt", so the stored name is compared scalar by scalar.
    func isAt(_ path: String) -> Bool {
        guard isSameItem(Self.of(path)) else { return false }
        let url = URL(fileURLWithPath: path)
        guard let stored = try? url.resourceValues(forKeys: [.nameKey]).name else { return true }
        return Array(stored.unicodeScalars) == Array((path as NSString).lastPathComponent.unicodeScalars)
    }
}

/// One file in a rename: where it was, the temporary name it passes through, where it goes.
/// Full paths, as stored on disk.
public struct RenameEntry: Codable, Sendable, Equatable {
    public let original: String
    public let temporary: String
    public let final: String
    /// The item being renamed, recorded before the first move. Nil in journals written before
    /// identities were recorded; those are recovered from the progress file alone.
    public var identity: FileIdentity?

    public init(original: String, temporary: String, final: String, identity: FileIdentity? = nil) {
        self.original = original
        self.temporary = temporary
        self.final = final
        self.identity = identity
    }
}

/// One file in a removal (Trash or permanent delete), or in a restore from the Trash.
public struct RemovalEntry: Codable, Sendable, Equatable {
    /// Where the file was, with its name as stored.
    public let original: String
    public let size: Int64
    /// The item planned for removal, so a file replaced since is not removed in its place.
    public var identity: FileIdentity?
    /// Where it is in the Trash, once moved there.
    public var trashed: String?
    /// Deleted for good (permanent delete only).
    public var removed: Bool
    /// Put back from the Trash.
    public var restored: Bool

    public init(original: String, size: Int64, identity: FileIdentity? = nil, trashed: String? = nil,
                removed: Bool = false, restored: Bool = false) {
        self.original = original
        self.size = size
        self.identity = identity
        self.trashed = trashed
        self.removed = removed
        self.restored = restored
    }
}

public struct JournalFailure: Codable, Sendable, Equatable {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

/// The record of one operation. The plan (entries) is written before the first file moves; each
/// completed move is appended to a progress file as it happens, so a crash at any point leaves
/// enough on disk to put every file back.
public struct Journal: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case rename, undo
        /// Moved to the Trash; `removals` says where each file went.
        case trash
        /// Deleted for good; can't be undone.
        case permanentDelete
        /// Put back from the Trash; `undoOf` is the trash operation.
        case restore

        /// Removals, restores: operations on `removals`, not on rename `entries`.
        public var isRemoval: Bool { self == .trash || self == .permanentDelete || self == .restore }
    }
    public enum State: String, Codable, Sendable {
        /// Started and not finished: the app stopped in the middle. Recovery is needed.
        case running
        case done
        /// A move failed and every completed move was reversed.
        case rolledBack
        /// A move failed and some moves could not be reversed; see `failures`.
        case failed
    }

    /// A rename that failed may have left items at temporary names; a removal or restore that failed
    /// changed nothing that needs fixing.
    public var needsAttention: Bool { state == .failed && !kind.isRemoval }

    /// A rename or undo cut off in the middle: recovery rolls it back or finishes it. Removals and
    /// restores are never recovered (their journal already says what went where).
    public var needsRecovery: Bool { state == .running && !kind.isRemoval }

    public let id: UUID
    public let created: Date
    public var kind: Kind
    /// For an undo: the operation it reverses.
    public var undoOf: UUID?
    public var entries: [RenameEntry]
    /// For trash, permanent delete and restore; nil for renames (and in journals from before removals).
    public var removals: [RemovalEntry]?
    public var state: State
    public var failures: [JournalFailure]
    /// Indices of entries moved to their temporary name. Filled from the progress file.
    public var completedPhase1: Set<Int>
    /// Indices of entries moved to their final name. Filled from the progress file.
    public var completedPhase2: Set<Int>
    public var finished: Date?

    public init(id: UUID = UUID(), created: Date = Date(), kind: Kind, undoOf: UUID? = nil, entries: [RenameEntry]) {
        self.id = id
        self.created = created
        self.kind = kind
        self.undoOf = undoOf
        self.entries = entries
        state = .running
        failures = []
        completedPhase1 = []
        completedPhase2 = []
    }

    /// A removal or restore journal.
    public init(id: UUID = UUID(), created: Date = Date(), kind: Kind, undoOf: UUID? = nil, removals: [RemovalEntry]) {
        self.init(id: id, created: created, kind: kind, undoOf: undoOf, entries: [])
        self.removals = removals
    }

    /// Where each file is right now, according to the journal.
    public func currentPath(of index: Int) -> String {
        if completedPhase2.contains(index) { return entries[index].final }
        if completedPhase1.contains(index) { return entries[index].temporary }
        return entries[index].original
    }
}

public extension Journal {
    /// Files this removal or restore actually handled: trashed, deleted or put back.
    var completedRemovals: Int { (removals ?? []).count(where: isHandled) }

    /// The files handled, in order, quoted by name; a trashed file the Trash renamed also by its name there.
    var handledNames: [String] {
        (removals ?? []).filter(isHandled).map { entry in
            let name = (entry.original as NSString).lastPathComponent
            guard kind == .trash, let trashed = entry.trashed.map({ ($0 as NSString).lastPathComponent }), trashed != name else {
                return "“\(name)”"
            }
            return "“\(name)” (in the Trash as “\(trashed)”)"
        }
    }

    private func isHandled(_ entry: RemovalEntry) -> Bool {
        switch kind {
        case .trash: entry.trashed != nil
        case .permanentDelete: entry.removed
        case .restore: entry.restored
        case .rename, .undo: false
        }
    }

    /// Files of this trash operation that are back where they were.
    var restoredCount: Int { (removals ?? []).count(where: \.restored) }

    /// The trash journal with every file one of `restores` put back marked as restored, also from a
    /// restore that stopped half way (its progress lists the files that went back).
    func mergingRestores(_ restores: [Journal]) -> Journal {
        guard kind == .trash, var merged = removals else { return self }
        func key(_ entry: RemovalEntry) -> String { entry.original + "\u{0}" + (entry.trashed ?? "") }
        let back = Set(restores.filter { $0.kind == .restore && $0.undoOf == id }
            .flatMap { $0.removals ?? [] }
            .filter(\.restored)
            .map(key))
        guard !back.isEmpty else { return self }
        for index in merged.indices where back.contains(key(merged[index])) {
            merged[index].restored = true
        }
        var journal = self
        journal.removals = merged
        return journal
    }
}
