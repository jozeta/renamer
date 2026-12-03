import Foundation
import FileCore

/// Checks proposals against the file system and each other before anything is renamed.
/// Earlier errors (from the pipeline) are kept; only `.ok` proposals are checked.
public enum Validator {
    /// - Parameters:
    ///   - folderContents: the names in a folder, exactly as stored (used to find names already taken).
    ///   - caseInsensitive: whether names in that folder are compared without case (most Mac volumes).
    public static func validate(
        _ proposals: [RenameProposal],
        protected: ProtectedPaths,
        folderContents: (URL) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] },
        caseInsensitive: (URL) -> Bool = Validator.volumeIsCaseInsensitive
    ) -> [RenameProposal] {
        var caseCache: [URL: Bool] = [:]
        func key(_ folder: URL, _ name: String) -> String {
            let insensitive = caseCache[folder] ?? caseInsensitive(folder)
            caseCache[folder] = insensitive
            // APFS compares names without regard to Unicode normalization, so NFC is always applied.
            let normalized = name.precomposedStringWithCanonicalMapping
            return folder.path + "/" + (insensitive ? normalized.lowercased() : normalized)
        }

        let changing = proposals.filter { $0.status == .ok }
        let sourceKeys = Set(changing.map { key(folder(of: $0), $0.item.name) })
        let stayingKeys = Set(proposals.filter { $0.status != .ok }.map { key(folder(of: $0), $0.item.name) })
        var targetCounts: [String: [String]] = [:]
        for proposal in changing {
            targetCounts[key(folder(of: proposal), proposal.newName), default: []].append(proposal.item.name)
        }
        let nested = nestedItems(changing)

        var contentsCache: [URL: Set<String>] = [:]
        func existingKeys(in folder: URL) -> Set<String> {
            if let cached = contentsCache[folder] { return cached }
            let keys = Set(folderContents(folder).map { key(folder, $0) })
            contentsCache[folder] = keys
            return keys
        }

        return proposals.map { proposal in
            guard proposal.status == .ok else { return proposal }
            var result = proposal
            let folder = folder(of: proposal)
            let targetKey = key(folder, proposal.newName)
            let others = (targetCounts[targetKey] ?? []).filter { $0 != proposal.item.name }

            if let reason = FileOperations.invalidNameReason(proposal.newName) {
                result.status = .error("Invalid name: \(reason).")
            } else if let rule = protectionProblem(proposal, folder: folder, protected: protected) {
                result.status = .error("Protected by “\(rule.path)”.")
            } else if nested.contains(proposal.item.url) {
                result.status = .error("This item and a folder around it are both being renamed. Rename the folder in a separate batch.")
            } else if let other = others.first {
                result.status = .error("Same new name as “\(other)”.")
            } else if stayingKeys.contains(targetKey)
                        || (existingKeys(in: folder).contains(targetKey) && !sourceKeys.contains(targetKey)) {
                result.status = .error("“\(proposal.newName)” already exists in this folder.")
            }

            if case .ok = result.status {
                result.warnings += warnings(for: proposal)
            }
            return result
        }
    }

    public static func volumeIsCaseInsensitive(_ folder: URL) -> Bool {
        let sensitive = try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        return !(sensitive ?? false)
    }

    private static func folder(of proposal: RenameProposal) -> URL {
        proposal.item.url.deletingLastPathComponent().standardizedFileURL
    }

    private static func protectionProblem(_ proposal: RenameProposal, folder: URL, protected: ProtectedPaths) -> PathRule? {
        let target = URL(fileURLWithPath: folder.path + "/" + proposal.newName)
        let rules = [protected.protection(for: proposal.item.url), protected.protection(for: target)].compactMap { $0 }
        if let denied = rules.first(where: { $0.kind == .deny }) { return denied }
        return proposal.item.isDirectory ? protected.protectedDescendant(of: proposal.item.url) : nil
    }

    /// Items that are inside another item of the batch, and the folders that contain them.
    private static func nestedItems(_ proposals: [RenameProposal]) -> Set<URL> {
        let folders = Dictionary(proposals.filter(\.item.isDirectory).map { ($0.item.url.standardizedFileURL.path, $0.item.url) },
                                 uniquingKeysWith: { first, _ in first })
        guard !folders.isEmpty else { return [] }
        var nested = Set<URL>()
        for proposal in proposals {
            var parent = proposal.item.url.standardizedFileURL.deletingLastPathComponent()
            while parent.path != "/" && !parent.path.isEmpty {
                if let folder = folders[parent.path] {
                    nested.insert(folder)
                    nested.insert(proposal.item.url)
                }
                parent = parent.deletingLastPathComponent()
            }
        }
        return nested
    }

    private static func warnings(for proposal: RenameProposal) -> [String] {
        var warnings: [String] = []
        if proposal.newName.hasPrefix(".") && !proposal.item.name.hasPrefix(".") {
            warnings.append("The new name starts with a dot, so the file will be hidden in Finder.")
        }
        if proposal.newName.contains(":") {
            warnings.append("Finder shows “:” as “/”.")
        }
        return warnings
    }
}
