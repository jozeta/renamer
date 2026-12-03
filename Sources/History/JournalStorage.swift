import Foundation

/// Writes journals: `<id>.json` holds the plan and outcome, `<id>.progress` one line per completed
/// move ("1 4" = phase 1, entry 4), appended and flushed to disk before the next move.
public final class JournalWriter: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()
    private var progressHandles: [UUID: FileHandle] = [:]

    public init(directory: URL) {
        self.directory = directory
    }

    /// Writes the journal file atomically (temporary file, flush, rename over the old one).
    public func write(_ journal: Journal) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(JournalDates.string(from: date))
        }
        var stored = journal
        // Progress lives in the progress file; the JSON keeps the plan and the outcome.
        if stored.state == .running {
            stored.completedPhase1 = []
            stored.completedPhase2 = []
        }
        let data = try encoder.encode(stored)
        let target = JournalReader.journalURL(id: journal.id, in: directory)
        let temporary = directory.appendingPathComponent(".\(journal.id.uuidString).tmp")
        FileManager.default.createFile(atPath: temporary.path, contents: nil)
        let handle = try FileHandle(forWritingTo: temporary)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, target.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: target.path])
        }
    }

    /// Records one completed move. Returns only after the line is on disk.
    public func recordProgress(_ id: UUID, phase: Int, index: Int) throws {
        try append("\(phase) \(index)\n", to: id)
    }

    /// Records one removed file: where it is in the Trash, or (nil) deleted for good. The path is
    /// JSON-encoded, since names can hold spaces and newlines.
    public func recordRemoval(_ id: UUID, index: Int, trashed: String?) throws {
        if let trashed {
            let encoded = String(bytes: try JSONEncoder().encode(trashed), encoding: .utf8) ?? "\"\""
            try append("t \(index) \(encoded)\n", to: id)
        } else {
            try append("x \(index)\n", to: id)
        }
    }

    /// Records one file put back from the Trash.
    public func recordRestored(_ id: UUID, index: Int) throws {
        try append("u \(index)\n", to: id)
    }

    private func append(_ line: String, to id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        let handle: FileHandle
        if let open = progressHandles[id] {
            handle = open
        } else {
            let url = JournalReader.progressURL(id: id, in: directory)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            progressHandles[id] = handle
        }
        try handle.write(contentsOf: Data(line.utf8))
        try handle.synchronize()
    }

    /// Closes the progress file once the journal's final state is written.
    public func close(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        try? progressHandles.removeValue(forKey: id)?.close()
    }
}

public enum JournalReader {
    static func journalURL(id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }

    static func progressURL(id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent("\(id.uuidString).progress")
    }

    /// Reads a journal and, while it is still running, its progress.
    public static func load(id: UUID, from directory: URL) throws -> Journal {
        try load(url: journalURL(id: id, in: directory))
    }

    public static func load(url: URL) throws -> Journal {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = JournalDates.date(from: text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(text)"))
            }
            return date
        }
        var journal = try decoder.decode(Journal.self, from: Data(contentsOf: url))
        guard journal.state == .running else { return journal }
        let progress = url.deletingPathExtension().appendingPathExtension("progress")
        let text = (try? String(contentsOf: progress, encoding: .utf8)) ?? ""
        for line in text.split(separator: "\n") {
            if let first = line.first, first.isLetter {
                applyRemovalLine(line, to: &journal)
                continue
            }
            let fields = line.split(separator: " ").compactMap { Int($0) }
            guard fields.count == 2, journal.entries.indices.contains(fields[1]) else { continue }
            if fields[0] == 1 { journal.completedPhase1.insert(fields[1]) }
            if fields[0] == 2 { journal.completedPhase2.insert(fields[1]) }
            // A negative phase marks a move undone during rollback or recovery.
            if fields[0] == -1 { journal.completedPhase1.remove(fields[1]) }
            if fields[0] == -2 { journal.completedPhase2.remove(fields[1]) }
        }
        return journal
    }

    /// `t <index> "<trash path>"`, `x <index>` (deleted) or `u <index>` (restored).
    private static func applyRemovalLine(_ line: Substring, to journal: inout Journal) {
        let fields = line.split(separator: " ", maxSplits: 2)
        guard fields.count >= 2, let index = Int(fields[1]), journal.removals?.indices.contains(index) == true else { return }
        switch fields[0] {
        case "t":
            guard fields.count == 3, let path = try? JSONDecoder().decode(String.self, from: Data(fields[2].utf8)) else { return }
            journal.removals?[index].trashed = path
        case "x": journal.removals?[index].removed = true
        case "u": journal.removals?[index].restored = true
        default: break
        }
    }
}

/// ISO 8601 with milliseconds, so operations started within the same second still sort in order.
/// Whole-second dates are still read.
enum JournalDates {
    static func string(from date: Date) -> String {
        formatter(fractional: true).string(from: date)
    }

    static func date(from text: String) -> Date? {
        formatter(fractional: true).date(from: text) ?? formatter(fractional: false).date(from: text)
    }

    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter
    }
}
