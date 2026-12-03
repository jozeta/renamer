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
    ]

    public init(rules: [PathRule], home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.rules = rules
        let homeComponents = Self.components(of: home.path)
        resolved = rules.map { rule in
            let path = rule.path
            let components: [String]
            if path == "~" || path.hasPrefix("~/") {
                components = homeComponents + Self.components(of: String(path.dropFirst()))
            } else {
                components = Self.components(of: path)
            }
            return (components, rule)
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
        let target = Self.components(of: Self.canonicalPath(url))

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

    public func isProtected(_ url: URL) -> Bool {
        protection(for: url)?.kind == .deny
    }

    // MARK: Path handling

    /// The real path: symlinks resolved where the item exists, and the /var, /tmp and /etc aliases
    /// of /private expanded where it doesn't. (Foundation's resolvingSymlinksInPath strips /private,
    /// which is the opposite of what a rule on /private needs.)
    static func canonicalPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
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
