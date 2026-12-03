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
/// A cache file that can't be opened is replaced by an empty one: it only ever saves time.
public final class HashCache: @unchecked Sendable {
    private var database: OpaquePointer?
    private let lock = NSLock()

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? open(url)) == nil {
            close()
            try? FileManager.default.removeItem(at: url)
            try open(url)
        }
    }

    deinit { close() }

    private func open(_ url: URL) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &database, flags, nil) == SQLITE_OK else {
            throw HashCacheError(message: "Can't open the hash cache.")
        }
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
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw HashCacheError(message: String(cString: sqlite3_errmsg(database)))
        }
    }

    /// The cached hashes, or nil when there are none or the file changed since.
    public func lookup(_ item: FileItem, algorithm: HashAlgorithm) -> CachedHashes? {
        lock.withLock {
            let sql = "SELECT volume, file_id, size, modified, partial, full FROM hashes WHERE path = ? AND algorithm = ?"
            guard let statement = prepare(sql) else { return nil }
            defer { sqlite3_finalize(statement) }
            bind(statement, 1, item.url.path)
            bind(statement, 2, algorithm.rawValue)
            guard sqlite3_step(statement) == SQLITE_ROW,
                  text(statement, 0) == item.volumeID,
                  int(statement, 1) == item.fileID.map(Int64.init(bitPattern:)),
                  sqlite3_column_int64(statement, 2) == item.size,
                  double(statement, 3) == item.modified?.timeIntervalSinceReferenceDate
            else { return nil }
            return CachedHashes(partial: text(statement, 4), full: text(statement, 5))
        }
    }

    /// Records hashes for the file as it is now. A nil hash keeps one stored earlier for the same,
    /// unchanged file.
    public func store(_ item: FileItem, algorithm: HashAlgorithm, partial: String?, full: String?) {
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
            bind(statement, 2, algorithm.rawValue)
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
            let gone = paths.filter { !FileManager.default.fileExists(atPath: $0) }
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
}
