import Foundation

/// A file the app keeps for itself (in Application Support), such as the "not duplicates" list.
/// Reads are size-checked; writes are atomic and create the folder.
public struct AppDataFile: Sendable {
    public let url: URL
    public let maximumSize: Int

    public init(url: URL, maximumSize: Int) {
        self.url = url
        self.maximumSize = maximumSize
    }

    /// The contents, nil when there is no file yet.
    public func load() -> Result<Data?, UserFileError> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .success(nil) }
        return Result { () throws(UserFileError) in try UserFiles.read(url, maximumSize: maximumSize) }.map { $0 }
    }

    public func save(_ data: Data) throws(UserFileError) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
    }
}
