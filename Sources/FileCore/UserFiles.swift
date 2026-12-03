import Foundation

public enum UserFileError: Error, Equatable, Sendable {
    case tooLarge
    case unreadable(String)
    case unwritable(String)
    case protected(String)

    public var message: String {
        switch self {
        case .tooLarge: "The file is too large."
        case let .unreadable(reason): "The file couldn’t be read: \(reason)"
        case let .unwritable(reason): "The file couldn’t be saved: \(reason)"
        case let .protected(reason): reason
        }
    }
}

/// Runs file work off the main actor and passes its typed error back. (A detached task alone loses
/// the error's type, so the work is wrapped in a `Result` for the trip.)
public func offMain<T: Sendable, E: Error>(_ work: @escaping @Sendable () throws(E) -> T) async throws(E) -> T {
    try await Task.detached(priority: .userInitiated) { () -> Result<T, E> in Result(catching: work) }.value.get()
}

/// Files the user picks in an open or save panel: presets to import, presets and reports to save.
public enum UserFiles {
    /// The file's contents. One larger than `maximumSize` is refused before anything is read.
    public static func read(_ url: URL, maximumSize: Int) throws(UserFileError) -> Data {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maximumSize else { throw .tooLarge }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        guard data.count <= maximumSize else { throw .tooLarge }
        return data
    }

    /// Writes atomically (a temporary file, then renamed into place). The save panel has already
    /// asked before replacing a file; protected folders are refused.
    public static func write(_ data: Data, to url: URL, protected: ProtectedPaths) throws(UserFileError) {
        if let rule = protected.protection(for: url), rule.kind == .deny {
            throw .protected(FileOperationError.protected(rule).message)
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
    }
}
