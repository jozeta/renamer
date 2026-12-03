import Foundation
import SQLite3

/// Hashes found earlier for a file that hasn't changed since.
public struct CachedHashes: Sendable, Equatable {
    public let partial: String?
    public let full: String?

    public init(partial: String?, full: String?) {
        self.partial = partial
        self.full = full
    }
}

/// Remembers file hashes between scans, in SQLite. An entry is used only while the file's path,
/// volume, file ID, size and modification date all still match, so a changed file is hashed again.
/// A cache file SQLite says is corrupt is replaced by an empty one (it only ever saves time); one
/// that is merely busy is waited for.
public final class HashCache: @unchecked Sendable {
    private var database: OpaquePointer?
    private let lock = NSLock()
    /// How long to wait for another connection's lock before giving up.
    static let busyTimeout: Int32 = 5_000

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try open(url)
        } catch let error as HashCacheError where error.isDamage {
            close()
            for suffix in ["", "-journal", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: url.path + suffix)
            }
            try open(url)
        }
    }

    deinit { close() }

    private func open(_ url: URL) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(url.path, &database, flags, nil)
        guard code == SQLITE_OK else {
            throw HashCacheError(message: "Can't open the hash cache.", code: code)
        }
        sqlite3_busy_timeout(database, Self.busyTimeout)
        try execute("""
            CREATE TABLE IF NOT EXISTS hashes (
                path TEXT NOT NULL, algorithm TEXT NOT NULL, volume TEXT, file_id INTEGER,
                size INTEGER NOT NULL, modified REAL, partial TEXT, full TEXT,
                PRIMARY KEY (path, algorithm))
            """)
    }

    private func close() {
        if let database { sqlite3_close_v2(database) }
        database = nil
    }

    private func execute(_ sql: String) throws {
        let code = sqlite3_exec(database, sql, nil, nil, nil)
        guard code == SQLITE_OK else {
            throw HashCacheError(message: String(cString: sqlite3_errmsg(database)), code: code)
        }
    }

    /// The cached hashes, or nil when there are none or the file changed since.
    public func lookup(_ item: FileItem, algorithm: HashAlgorithm) -> CachedHashes? {
        lookup(item, key: algorithm.rawValue)
    }

    /// Records hashes for the file as it is now. A nil hash keeps one stored earlier for the same,
    /// unchanged file.
    public func store(_ item: FileItem, algorithm: HashAlgorithm, partial: String?, full: String?) {
        store(item, key: algorithm.rawValue, partial: partial, full: full)
    }

    /// The cached perceptual hash of `kind` (such as "dct"), or nil when there is none or the file
    /// changed since. Kept in the same table as content hashes, under their own key.
    public func perceptual(_ item: FileItem, kind: String) -> UInt64? {
        lookup(item, key: Self.perceptualKey(kind))?.full.flatMap { UInt64($0, radix: 16) }
    }

    public func storePerceptual(_ item: FileItem, kind: String, hash: UInt64) {
        store(item, key: Self.perceptualKey(kind), partial: nil, full: String(hash, radix: 16))
    }

    private static func perceptualKey(_ kind: String) -> String { "p-\(kind)-v1" }

    private func lookup(_ item: FileItem, key: String) -> CachedHashes? {
        lock.withLock {
            let sql = "SELECT volume, file_id, size, modified, partial, full FROM hashes WHERE path = ? AND algorithm = ?"
            guard let statement = prepare(sql) else { return nil }
            defer { sqlite3_finalize(statement) }
            bind(statement, 1, item.url.path)
            bind(statement, 2, key)
            guard sqlite3_step(statement) == SQLITE_ROW,
                  text(statement, 0) == item.volumeID,
                  int(statement, 1) == item.fileID.map(Int64.init(bitPattern:)),
                  sqlite3_column_int64(statement, 2) == item.size,
                  double(statement, 3) == item.modified?.timeIntervalSinceReferenceDate
            else { return nil }
            return CachedHashes(partial: text(statement, 4), full: text(statement, 5))
        }
    }

    private func store(_ item: FileItem, key: String, partial: String?, full: String?) {
        lock.withLock {
            let unchanged = "volume IS excluded.volume AND file_id IS excluded.file_id "
                + "AND size = excluded.size AND modified IS excluded.modified"
            let sql = """
                INSERT INTO hashes (path, algorithm, volume, file_id, size, modified, partial, full)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (path, algorithm) DO UPDATE SET
                    partial = CASE WHEN \(unchanged) THEN COALESCE(excluded.partial, partial) ELSE excluded.partial END,
                    full = CASE WHEN \(unchanged) THEN COALESCE(excluded.full, full) ELSE excluded.full END,
                    volume = excluded.volume, file_id = excluded.file_id,
                    size = excluded.size, modified = excluded.modified
                """
            guard let statement = prepare(sql) else { return }
            defer { sqlite3_finalize(statement) }
            bind(statement, 1, item.url.path)
            bind(statement, 2, key)
            bind(statement, 3, item.volumeID)
            if let fileID = item.fileID { sqlite3_bind_int64(statement, 4, Int64(bitPattern: fileID)) }
            sqlite3_bind_int64(statement, 5, item.size)
            if let modified = item.modified { sqlite3_bind_double(statement, 6, modified.timeIntervalSinceReferenceDate) }
            bind(statement, 7, partial)
            bind(statement, 8, full)
            sqlite3_step(statement)
        }
    }

    /// Removes entries for files that no longer exist. Returns how many were removed.
    @discardableResult
    public func removeMissing() -> Int {
        lock.withLock {
            var paths: [String] = []
            if let statement = prepare("SELECT DISTINCT path FROM hashes") {
                while sqlite3_step(statement) == SQLITE_ROW { if let path = text(statement, 0) { paths.append(path) } }
                sqlite3_finalize(statement)
            }
            // A file on a drive that isn't plugged in hasn't gone; keep its hashes for next time.
            let gone = paths.filter { Self.volumeIsMounted(for: $0) && !FileManager.default.fileExists(atPath: $0) }
            guard !gone.isEmpty, let statement = prepare("DELETE FROM hashes WHERE path = ?") else { return 0 }
            defer { sqlite3_finalize(statement) }
            try? execute("BEGIN")
            for path in gone {
                bind(statement, 1, path)
                sqlite3_step(statement)
                sqlite3_reset(statement)
            }
            try? execute("COMMIT")
            return gone.count
        }
    }

    /// The number of entries (all algorithms).
    public var count: Int {
        lock.withLock {
            guard let statement = prepare("SELECT COUNT(*) FROM hashes") else { return 0 }
            defer { sqlite3_finalize(statement) }
            return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int64(statement, 0)) : 0
        }
    }

    /// False for a path under /Volumes/<name> when that volume isn't mounted.
    static func volumeIsMounted(for path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "Volumes" else { return true }
        return FileManager.default.fileExists(atPath: "/Volumes/" + parts[1])
    }

    // MARK: SQLite helpers

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func prepare(_ sql: String) -> OpaquePointer? {
        var statement: OpaquePointer?
        return sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK ? statement : nil
    }

    private func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(statement, index, value, -1, Self.transient) } else { sqlite3_bind_null(statement, index) }
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    private func int(_ statement: OpaquePointer, _ column: Int32) -> Int64? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_int64(statement, column)
    }

    private func double(_ statement: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }
}

public struct HashCacheError: Error, Sendable {
    public let message: String
    /// The SQLite result code.
    public var code: Int32 = SQLITE_ERROR

    /// The file is damaged or isn't a database (not just busy or locked).
    var isDamage: Bool {
        let primary = code & 0xFF
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }
}
