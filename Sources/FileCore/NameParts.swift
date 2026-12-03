import Foundation

/// What counts as a file's extension.
public enum ExtensionPolicy: String, Codable, Sendable, CaseIterable {
    /// The last dot-separated component, except known compound extensions such as `tar.gz`.
    case lastWithCompound
    /// Always only the last dot-separated component.
    case lastOnly
    /// Everything after the first dot (`photo.backup.jpg` → `backup.jpg`).
    case afterFirstDot

    /// Extensions made of two parts that are treated as one.
    public static let compoundExtensions = ["tar.gz", "tar.bz2", "tar.xz", "tar.zst"]
}

/// A filename split into the part renames work on (`stem`) and its extension (`ext`, without the dot).
public struct NameParts: Equatable, Hashable, Sendable {
    public let stem: String
    public let ext: String

    public init(stem: String, ext: String) {
        self.stem = stem
        self.ext = ext
    }

    /// The filename these parts make up again.
    public var filename: String { ext.isEmpty ? stem : "\(stem).\(ext)" }

    public static func split(_ filename: String, policy: ExtensionPolicy) -> NameParts {
        // A leading dot marks a hidden file, not an extension: ".zshrc" has none, ".a.txt" has "txt".
        let leadingDot = filename.hasPrefix(".")
        let body = leadingDot ? String(filename.dropFirst()) : filename
        let prefix = leadingDot ? "." : ""

        // No dot, or a trailing dot ("report."): no extension, and the stem keeps the whole name so
        // the parts rebuild it exactly.
        guard let lastDot = body.lastIndex(of: "."), body.index(after: lastDot) != body.endIndex else {
            return NameParts(stem: filename, ext: "")
        }

        let splitIndex: String.Index
        switch policy {
        case .lastOnly:
            splitIndex = lastDot
        case .afterFirstDot:
            splitIndex = body.firstIndex(of: ".") ?? lastDot
        case .lastWithCompound:
            let lowered = body.lowercased()
            if let compound = ExtensionPolicy.compoundExtensions.first(where: { lowered.hasSuffix(".\($0)") }),
               body.count > compound.count + 1 {
                splitIndex = body.index(body.endIndex, offsetBy: -(compound.count + 1))
            } else {
                splitIndex = lastDot
            }
        }

        let stem = String(body[..<splitIndex])
        let ext = String(body[body.index(after: splitIndex)...])
        return NameParts(stem: prefix + stem, ext: ext)
    }
}
