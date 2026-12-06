import Foundation

/// One entry in the protected-folders list: everything under `path` is protected (`deny`) or
/// explicitly not (`allow`). `path` may start with `~` for the user's home folder.
public struct PathRule: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case allow, deny }

    public var path: String
    public var kind: Kind

    public init(path: String, kind: Kind) {
        self.path = path
        self.kind = kind
    }
}

/// Decides whether an item may be renamed or removed. The rule with the longest matching path wins,
/// so an `allow` inside a `deny` (iCloud Drive inside ~/Library) works, and the other way round.
/// Contents of library packages (Photos libraries, apps) are always protected: changing files
/// inside them corrupts the package.
public struct ProtectedPaths: Sendable {
    public let rules: [PathRule]
    private let resolved: [(components: [String], rule: PathRule)]

    /// Package types whose contents are never changed, whatever the rules say.
    public static let sealedPackageExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "aplibrary", "musiclibrary", "tvlibrary", "app",
        // Lightroom Classic previews and libraries, Capture One catalogues and sessions.
        "lrdata", "lrlibrary", "cocatalog", "cosessiondb",
    ]

    public init(rules: [PathRule], home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.rules = rules
        resolved = rules.map { rule in
            let path = rule.path
            let expanded = path == "~" || path.hasPrefix("~/") ? home.path + path.dropFirst() : path
            // Canonicalized like the paths being checked, so /var/x and /private/var/x are the same rule.
            return (Self.components(of: Self.resolvedPath(URL(fileURLWithPath: expanded).standardizedFileURL.path)), rule)
        }
    }

    public static func defaultRules() -> [PathRule] {
        ["/System", "/Library", "/usr", "/bin", "/sbin", "/private", "/Applications", "~/Library"]
            .map { PathRule(path: $0, kind: .deny) }
        + ["~/Library/Mobile Documents", "~/Library/CloudStorage"]
            .map { PathRule(path: $0, kind: .allow) }
    }

    /// The rule that decides this item, if any. A sealed package's contents get a synthetic deny rule.
    public func protection(for url: URL) -> PathRule? {
        protection(components: Self.components(of: Self.itemPath(url)))
    }

    /// The same as `protection(for:)` for an item called `name` in a folder resolved with
    /// `resolvedFolder(of:)`. A batch resolves each folder once instead of once per item.
    public func protection(forName name: String, inResolvedFolder folder: String) -> PathRule? {
        protection(components: Self.components(of: Self.join(folder, name)))
    }

    /// The folder an item is in, with symlinks resolved: what `protection(forName:inResolvedFolder:)` takes.
    public static func resolvedFolder(of url: URL) -> String {
        resolvedPath((url.standardizedFileURL.path as NSString).deletingLastPathComponent)
    }

    private func protection(components target: [String]) -> PathRule? {

        // Contents of a sealed package: any ancestor (not the item itself) is such a package.
        for (index, component) in target.dropLast().enumerated() {
            let ext = (component as NSString).pathExtension.lowercased()
            if Self.sealedPackageExtensions.contains(ext) {
                return PathRule(path: "/" + target[...index].joined(separator: "/"), kind: .deny)
            }
        }

        return resolved
            .filter { target.starts(with: $0.components) }
            .max { $0.components.count < $1.components.count }?
            .rule
    }

    /// A deny rule strictly inside this folder, if any. Renaming or removing the folder would move
    /// that protected folder out from under its rule, so callers refuse it.
    public func protectedDescendant(of url: URL) -> PathRule? {
        let folder = Self.components(of: Self.itemPath(url))
        return resolved.first {
            $0.rule.kind == .deny && $0.components.count > folder.count && $0.components.starts(with: folder)
        }?.rule
    }

    public func isProtected(_ url: URL) -> Bool {
        protection(for: url)?.kind == .deny
    }

    // MARK: Path handling

    /// Where an item really is: its parent folder with symlinks resolved, plus its own name as is.
    /// A symbolic link is judged by where it sits, not by where it points, because renaming or
    /// removing it changes the link, not its target.
    static func itemPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        guard path != "/" else { return path }
        let parent = resolvedFolder(of: url)
        return join(parent, (path as NSString).lastPathComponent)
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/" + name : folder + "/" + name
    }

    /// The real path with every symlink resolved where it exists, and the /var, /tmp and /etc aliases
    /// of /private expanded where it doesn't. (Foundation's resolvingSymlinksInPath strips /private,
    /// which is the opposite of what a rule on /private needs.)
    static func resolvedPath(_ path: String) -> String {
        if let real = realpath(path, nil) {
            defer { free(real) }
            return String(cString: real)
        }
        for alias in ["/var", "/tmp", "/etc"] where path == alias || path.hasPrefix(alias + "/") {
            return "/private" + path
        }
        return path
    }

    private static func components(of path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }
}
