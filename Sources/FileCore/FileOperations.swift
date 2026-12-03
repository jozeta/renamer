import Foundation

public enum FileOperationError: Error, Equatable, Sendable {
    case protected(PathRule)
    case targetExists(URL)
    case sourceMissing(URL)
    case invalidName(String)
    case system(String)

    /// A sentence for the UI.
    public var message: String {
        switch self {
        case .protected(let rule): "This location is protected (\(rule.path)). Change it in Settings → Safety."
        case .targetExists(let url): "“\(url.lastPathComponent)” already exists in this folder."
        case .sourceMissing(let url): "“\(url.lastPathComponent)” no longer exists."
        case .invalidName(let reason): "Invalid name: \(reason)."
        case .system(let message): message
        }
    }
}

/// The only place the app changes files. Every call reports its outcome; nothing is overwritten.
public actor FileOperations {
    private let protected: ProtectedPaths
    static let maxNameBytes = 255

    public init(protected: ProtectedPaths) {
        self.protected = protected
    }

    /// Renames an item within its folder. Refuses to replace another item. A rename that only
    /// changes letter case or Unicode normalization goes through a temporary name, because the
    /// file system sees the old and new names as the same entry.
    public func rename(_ url: URL, to newName: String) -> Result<URL, FileOperationError> {
        let source = url.standardizedFileURL
        if let reason = Self.invalidNameReason(newName) { return .failure(.invalidName(reason)) }
        guard let sourceID = Self.identity(source.path) else { return .failure(.sourceMissing(source)) }

        // Paths are built as strings: URL decomposes names (NFD), which would make it impossible to
        // write a precomposed name. The file system gets exactly the bytes of `newName`.
        let folder = source.deletingLastPathComponent().path
        let sourcePath = source.path
        let targetPath = (folder.hasSuffix("/") ? folder : folder + "/") + newName
        let target = URL(fileURLWithPath: targetPath)
        // Both ends must be allowed, and a folder may not carry a protected folder away with it.
        let denied = [protected.protection(for: source), protected.protection(for: target)]
            .compactMap { $0 }.first { $0.kind == .deny }
        if let rule = denied ?? protected.protectedDescendant(of: source) {
            return .failure(.protected(rule))
        }
        let currentName = (try? source.resourceValues(forKeys: [.nameKey]).name) ?? source.lastPathComponent
        if Array(currentName.unicodeScalars) == Array(newName.unicodeScalars) {
            return .success(source)
        }

        if let targetID = Self.identity(targetPath) {
            guard targetID == sourceID else { return .failure(.targetExists(target)) }
            // Same entry under another spelling (case or normalization): step through a temporary name.
            let temporaryPath = (folder.hasSuffix("/") ? folder : folder + "/") + ".renamer-\(UUID().uuidString)"
            if let error = Self.move(sourcePath, to: temporaryPath) { return .failure(error) }
            if let error = Self.move(temporaryPath, to: targetPath) {
                if Self.move(temporaryPath, to: sourcePath) != nil {
                    // Say where the file is now, so it can be found and recovered.
                    return .failure(.system("\(error.message) The file was left as “\(temporaryPath)”."))
                }
                return .failure(error)
            }
            return .success(target)
        }

        if let error = Self.move(sourcePath, to: targetPath) { return .failure(error) }
        return .success(target)
    }

    // MARK: Helpers

    /// Why a filename can't be used, or nil when it can.
    public static func invalidNameReason(_ name: String) -> String? {
        if name.isEmpty { return "the name is empty" }
        if name == "." || name == ".." { return "“\(name)” is reserved" }
        if name.contains("/") { return "names can't contain “/”" }
        if name.unicodeScalars.contains("\u{0}") { return "names can't contain a null character" }
        if name.utf8.count > maxNameBytes { return "the name is longer than \(maxNameBytes) bytes" }
        return nil
    }

    /// (device, inode) of an item, without following a final symlink. nil when it doesn't exist.
    private static func identity(_ path: String) -> [UInt64]? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return [UInt64(info.st_dev), UInt64(info.st_ino)]
    }

    /// Atomic rename that fails instead of replacing an existing item.
    private static func move(_ source: String, to target: String) -> FileOperationError? {
        guard renamex_np(source, target, UInt32(RENAME_EXCL)) != 0 else { return nil }
        let code = errno
        if code == EEXIST { return .targetExists(URL(fileURLWithPath: target)) }
        if code == ENOENT { return .sourceMissing(URL(fileURLWithPath: source)) }
        return .system(String(cString: strerror(code)))
    }
}
