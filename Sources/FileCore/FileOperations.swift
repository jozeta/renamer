import Foundation

public enum FileOperationError: Error, Equatable, Sendable {
    case protected(PathRule)
    case targetExists(URL)
    case sourceMissing(URL)
    case invalidName(String)
    case trashUnavailable(URL)
    case system(String)

    /// A sentence for the UI.
    public var message: String {
        switch self {
        case .protected(let rule): "This location is protected (\(rule.path)). Change it in Settings → Safety."
        case .targetExists(let url): "“\(url.lastPathComponent)” already exists in this folder."
        case .sourceMissing(let url): "“\(url.lastPathComponent)” no longer exists."
        case .invalidName(let reason): "Invalid name: \(reason)."
        case .trashUnavailable(let url): "“\(url.lastPathComponent)” can't be moved to the Trash on this volume. Nothing was deleted."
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

    // MARK: Trash

    /// Whether the volume holding this item has a Trash (network and some external drives don't).
    public nonisolated static func hasTrash(for url: URL) -> Bool {
        if (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)) != nil {
            return true
        }
        // A local drive gets its Trash folder the first time something is trashed there, so a missing
        // one doesn't mean there is none; network volumes have none.
        let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsReadOnlyKey])
        return values?.volumeIsLocal == true && values?.volumeIsReadOnly != true
    }

    /// The items on volumes without a Trash, each volume checked once.
    public nonisolated static func withoutTrash(_ urls: [URL], check: (URL) -> Bool = hasTrash(for:)) -> Set<URL> {
        var byVolume: [URL: Bool] = [:]
        var result = Set<URL>()
        for url in urls {
            let volume = (try? url.resourceValues(forKeys: [.volumeURLKey]).volume) ?? url
            let has = byVolume[volume] ?? check(url)
            byVolume[volume] = has
            if !has { result.insert(url) }
        }
        return result
    }

    /// Moves an item to the Trash and returns where it is now. Never deletes it instead: a volume
    /// without a Trash is reported as `.trashUnavailable`.
    public func trash(_ url: URL) -> Result<URL, FileOperationError> {
        let source = url.standardizedFileURL
        if let rule = denial(for: source) { return .failure(.protected(rule)) }
        guard Self.identity(source.path) != nil else { return .failure(.sourceMissing(source)) }
        do {
            var location: NSURL?
            try FileManager.default.trashItem(at: source, resultingItemURL: &location)
            guard let location = location as URL? else { return .failure(.system("The Trash didn't say where the item went.")) }
            return .success(location)
        } catch let error as CocoaError where error.code == .featureUnsupported {
            return .failure(.trashUnavailable(source))
        } catch {
            if Self.identity(source.path) == nil { return .failure(.sourceMissing(source)) }
            return .failure(.system(error.localizedDescription))
        }
    }

    /// Moves a trashed item back. Never replaces anything at the original path.
    public func restore(_ trashed: URL, to original: URL) -> Result<Void, FileOperationError> {
        restore(trashed, toPath: original.standardizedFileURL.path)
    }

    /// As `restore(_:to:)`, with the original path as stored (a `URL` would decompose an NFC name).
    public func restore(_ trashed: URL, toPath original: String) -> Result<Void, FileOperationError> {
        let target = URL(fileURLWithPath: original)
        if let rule = denial(for: target) { return .failure(.protected(rule)) }
        let source = trashed.standardizedFileURL
        guard Self.identity(source.path) != nil else { return .failure(.sourceMissing(source)) }
        if Self.identity(original) != nil { return .failure(.targetExists(target)) }
        if let error = Self.move(source.path, to: original) {
            if case .sourceMissing = error { return .failure(.sourceMissing(source)) }
            return .failure(error)
        }
        return .success(())
    }

    /// Deletes an item for good. Only for the separate, confirmed permanent-delete action.
    public func deletePermanently(_ url: URL) -> Result<Void, FileOperationError> {
        let source = url.standardizedFileURL
        if let rule = denial(for: source) { return .failure(.protected(rule)) }
        guard Self.identity(source.path) != nil else { return .failure(.sourceMissing(source)) }
        do {
            try FileManager.default.removeItem(at: source)
            return .success(())
        } catch {
            return .failure(.system(error.localizedDescription))
        }
    }

    /// The rule that forbids changing this item: a deny rule on it, or a protected item inside it.
    private func denial(for url: URL) -> PathRule? {
        if let rule = protected.protection(for: url), rule.kind == .deny { return rule }
        return protected.protectedDescendant(of: url)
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
