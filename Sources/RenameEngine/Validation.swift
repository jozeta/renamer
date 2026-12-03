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

        var contentsCache: [URL: Set<String>] = [:]
        func existingKeys(in folder: URL) -> Set<String> {
            if let cached = contentsCache[folder] { return cached }
            let keys = Set(folderContents(folder).map { key(folder, $0) })
            contentsCache[folder] = keys
            return keys
        }

        // A rejected proposal keeps its old name, which can block another proposal's target, so check
        // again until no new rejections appear. Errors are only ever added, so this ends.
        var results = proposals
        var rejectedSomething = true
        while rejectedSomething {
            rejectedSomething = false
            let changing = results.filter { $0.status == .ok }
            let sourceKeys = Set(changing.map { key(folder(of: $0), $0.item.name) })
            let stayingKeys = Set(results.filter { $0.status != .ok }.map { key(folder(of: $0), $0.item.name) })
            var targetCounts: [String: [String]] = [:]
            for proposal in changing {
                targetCounts[key(folder(of: proposal), proposal.newName), default: []].append(proposal.item.name)
            }
            let nested = nestedItems(changing)

            for index in results.indices where results[index].status == .ok {
                let proposal = results[index]
                let folder = folder(of: proposal)
                let targetKey = key(folder, proposal.newName)
                let taken = existingKeys(in: folder).contains(targetKey) && !sourceKeys.contains(targetKey)
                let problem = problem(for: proposal, protected: protected, nested: nested,
                                      sameTarget: (targetCounts[targetKey] ?? []).filter { $0 != proposal.item.name },
                                      taken: taken || stayingKeys.contains(targetKey))
                if let problem {
                    results[index].status = .error(problem)
                    rejectedSomething = true
                }
            }
        }

        return results.map { proposal in
            guard case .ok = proposal.status else { return proposal }
            var result = proposal
            result.warnings += warnings(for: proposal)
            return result
        }
    }

    /// Why one proposal can't be renamed as part of this batch, or nil when it can.
    private static func problem(for proposal: RenameProposal, protected: ProtectedPaths,
                                nested: Set<URL>, sameTarget: [String], taken: Bool) -> String? {
        let folder = folder(of: proposal)
        if let reason = FileOperations.invalidNameReason(proposal.newName) { return "Invalid name: \(reason)." }
        if let rule = protectionProblem(proposal, folder: folder, protected: protected) {
            return "Protected by “\(rule.path)”."
        }
        if nested.contains(proposal.item.url) {
            return "This item and a folder around it are both being renamed. Rename the folder in a separate batch."
        }
        if let other = sameTarget.first { return "Same new name as “\(other)”." }
        if taken { return "“\(proposal.newName)” already exists in this folder." }
        return nil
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
