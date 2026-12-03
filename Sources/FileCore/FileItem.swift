import Foundation
import UniformTypeIdentifiers

/// One file or folder on disk, with the metadata the app shows and works with.
/// A snapshot: it does not change when the file does.
public struct FileItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    /// The name of the folder it is in, exactly as stored (URL can decompose it to NFD).
    public let parentName: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymlink: Bool
    public let isHidden: Bool
    /// Size in bytes; 0 for folders.
    public let size: Int64
    public let created: Date?
    public let modified: Date?
    public let accessed: Date?
    public let contentType: UTType?
    /// The file system's identifier (inode); the same for hard links to one file.
    public let fileID: UInt64?
    public let volumeID: String?
    public let isReadable: Bool
    public let isWritable: Bool
    /// An iCloud or File Provider item whose contents are not on this Mac.
    public let isCloudPlaceholder: Bool

    public func nameParts(_ policy: ExtensionPolicy = .lastWithCompound) -> NameParts {
        NameParts.split(name, policy: policy)
    }

    static let resourceKeys: Set<URLResourceKey> = [
        .nameKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey,
        .creationDateKey, .contentModificationDateKey, .contentAccessDateKey, .contentTypeKey,
        .fileIdentifierKey, .volumeUUIDStringKey, .isReadableKey, .isWritableKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ]

    private static func storedName(of folder: URL) -> String {
        (try? folder.resourceValues(forKeys: [.nameKey]).name) ?? folder.lastPathComponent
    }

    /// Reads one item's metadata. Symbolic links are described, not followed.
    public static func load(_ url: URL) throws -> FileItem {
        let fileURL = url.standardizedFileURL
        // Check existence without following a final symlink, so a dangling link still loads.
        var info = stat()
        guard lstat(fileURL.path, &info) == 0 else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: fileURL.path])
        }
        return try make(fileURL, values: fileURL, parentName: storedName(of: fileURL.deletingLastPathComponent()))
    }

    /// For a child of a folder listing fetched with `resourceKeys`: reads the values the listing
    /// prefetched (a new URL would fetch them again) and takes the folder's name from the caller.
    /// The item's URL is built from `folder` (already standardized), so it is the same URL `load(_:)`
    /// gives; the listed one can differ (/private/var instead of /var). The listing has just seen the
    /// item, so there is no separate existence check.
    static func load(listed url: URL, in folder: URL, parentName: String) throws -> FileItem {
        let identity = folder.appendingPathComponent(url.lastPathComponent, isDirectory: url.hasDirectoryPath)
        return try make(identity, values: url, parentName: parentName)
    }

    /// The stored name of a folder (as `parentName` of the items in it).
    static func folderName(_ folder: URL) -> String { storedName(of: folder) }

    private static func make(_ fileURL: URL, values source: URL, parentName: String) throws -> FileItem {
        let values = try source.resourceValues(forKeys: resourceKeys)
        let isSymlink = values.isSymbolicLink ?? false
        let isDirectory = (values.isDirectory ?? false) && !isSymlink
        let downloadStatus = values.ubiquitousItemDownloadingStatus
        // Only "not downloaded" means the contents are missing; "downloaded" is a local copy with a
        // newer version in the cloud, and it can be read.
        let isPlaceholder = (values.isUbiquitousItem ?? false) && downloadStatus == .notDownloaded

        return FileItem(
            url: fileURL,
            name: values.name ?? fileURL.lastPathComponent,
            parentName: parentName,
            isDirectory: isDirectory,
            isPackage: values.isPackage ?? false,
            isSymlink: isSymlink,
            isHidden: values.isHidden ?? fileURL.lastPathComponent.hasPrefix("."),
            size: isDirectory ? 0 : Int64(values.fileSize ?? 0),
            created: values.creationDate,
            modified: values.contentModificationDate,
            accessed: values.contentAccessDate,
            contentType: values.contentType,
            fileID: values.fileIdentifier,
            volumeID: values.volumeUUIDString,
            isReadable: values.isReadable ?? false,
            isWritable: values.isWritable ?? false,
            isCloudPlaceholder: isPlaceholder
        )
    }
}
