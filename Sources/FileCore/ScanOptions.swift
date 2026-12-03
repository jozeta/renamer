import Foundation

/// What a scan includes. The defaults are the safe choice: no hidden files, no following links,
/// packages (apps, Photos libraries) treated as single items.
public struct ScanOptions: Codable, Equatable, Sendable {
    public var recursive = true
    /// How deep to go below each root; the root's direct children are depth 1. nil = no limit.
    public var maxDepth: Int?
    public var includeHidden = false
    public var followSymlinks = false
    public var descendIntoPackages = false
    /// Only files with these extensions (lowercase, no dot). Empty means all.
    public var includeExtensions: Set<String> = []
    public var excludeExtensions: Set<String> = []
    public var excludedFolders: [URL] = []
    public var minSize: Int64?
    public var maxSize: Int64?
    /// Also emit the folders found below the roots as items (for renaming folders).
    public var includeFolders = false

    public init() {}

    /// The deepest level to visit, combining `recursive` and `maxDepth`.
    var effectiveMaxDepth: Int? { recursive ? maxDepth : 1 }
}

/// Something that could not be read during a scan. Never dropped: the UI lists every one.
public struct ScanIssue: Sendable, Equatable {
    public let url: URL
    public let message: String

    public init(url: URL, message: String) {
        self.url = url
        self.message = message
    }
}

public struct ScanProgress: Sendable, Equatable {
    public var filesFound = 0
    public var foldersVisited = 0
    public var issues = 0
    public var currentPath = ""

    public init() {}
}

public enum ScanEvent: Sendable {
    case items([FileItem])
    case issue(ScanIssue)
    case progress(ScanProgress)
    /// Always the last event of a scan that wasn't cancelled.
    case finished(ScanProgress)
}
