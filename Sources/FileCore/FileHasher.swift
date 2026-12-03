import CryptoKit
import Foundation

/// The hash used to decide that two files have identical content.
public enum HashAlgorithm: String, Codable, Sendable, CaseIterable {
    case sha256
    /// Compatibility only (to compare with other tools' lists); not collision resistant.
    case sha1
    /// Compatibility only (to compare with other tools' lists); not collision resistant.
    case md5

    public var title: String {
        switch self {
        case .sha256: "SHA-256"
        case .sha1: "SHA-1 (compatibility)"
        case .md5: "MD5 (compatibility)"
        }
    }
}

/// Streaming file hashes, as lowercase hex.
public enum FileHasher {
    /// Bytes read from each end of a file for the partial hash.
    public static let partialWindow = 64 * 1024
    static let chunkSize = 1 << 20

    /// A cheap first filter: the first and last 64 KiB (the whole file when it is no larger than both).
    /// Equal partial hashes prove nothing; different ones prove the files differ.
    public static func partial(_ url: URL, algorithm: HashAlgorithm) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        var hasher = AnyHasher(algorithm)
        if size <= UInt64(partialWindow * 2) {
            hasher.update(try handle.readToEnd() ?? Data())
        } else {
            hasher.update(try handle.read(upToCount: partialWindow) ?? Data())
            try handle.seek(toOffset: size - UInt64(partialWindow))
            hasher.update(try handle.read(upToCount: partialWindow) ?? Data())
        }
        return hasher.finalize()
    }

    /// The hash of the whole file, read in 1 MiB chunks. Throws `CancellationError` as soon as
    /// `isCancelled` returns true (checked before every chunk).
    public static func full(_ url: URL, algorithm: HashAlgorithm, isCancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = AnyHasher(algorithm)
        while true {
            if isCancelled() { throw CancellationError() }
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            hasher.update(chunk)
        }
        return hasher.finalize()
    }
}

private enum AnyHasher {
    case sha256(SHA256)
    case sha1(Insecure.SHA1)
    case md5(Insecure.MD5)

    init(_ algorithm: HashAlgorithm) {
        switch algorithm {
        case .sha256: self = .sha256(SHA256())
        case .sha1: self = .sha1(Insecure.SHA1())
        case .md5: self = .md5(Insecure.MD5())
        }
    }

    mutating func update(_ data: Data) {
        switch self {
        case .sha256(var hasher): hasher.update(data: data); self = .sha256(hasher)
        case .sha1(var hasher): hasher.update(data: data); self = .sha1(hasher)
        case .md5(var hasher): hasher.update(data: data); self = .md5(hasher)
        }
    }

    func finalize() -> String {
        let bytes: [UInt8] = switch self {
        case .sha256(let hasher): Array(hasher.finalize())
        case .sha1(let hasher): Array(hasher.finalize())
        case .md5(let hasher): Array(hasher.finalize())
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
