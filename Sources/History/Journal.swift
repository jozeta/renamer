import Foundation

/// One file in a rename: where it was, the temporary name it passes through, where it goes.
/// Full paths, as stored on disk.
public struct RenameEntry: Codable, Sendable, Equatable {
    public let original: String
    public let temporary: String
    public let final: String

    public init(original: String, temporary: String, final: String) {
        self.original = original
        self.temporary = temporary
        self.final = final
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
    public enum Kind: String, Codable, Sendable { case rename, undo }
    public enum State: String, Codable, Sendable {
        /// Started and not finished: the app stopped in the middle. Recovery is needed.
        case running
        case done
        /// A move failed and every completed move was reversed.
        case rolledBack
        /// A move failed and some moves could not be reversed; see `failures`.
        case failed
    }

    public let id: UUID
    public let created: Date
    public var kind: Kind
    /// For an undo: the operation it reverses.
    public var undoOf: UUID?
    public var entries: [RenameEntry]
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

    /// Where each file is right now, according to the journal.
    public func currentPath(of index: Int) -> String {
        if completedPhase2.contains(index) { return entries[index].final }
        if completedPhase1.contains(index) { return entries[index].temporary }
        return entries[index].original
    }
}
