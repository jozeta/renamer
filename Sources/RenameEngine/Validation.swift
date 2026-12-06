import Foundation
import FileCore

/// Checks proposals against the file system and each other before anything is renamed.
/// Earlier errors (from the pipeline) are kept; only `.ok` proposals are checked.
public enum Validator {
    /// - Parameters:
    ///   - folderContents: the names in a folder, exactly as stored (used to find names already taken).
    ///   - collisions: whether colliding names are reported or given a distinguisher such as " (2)".
    ///   - caseInsensitive: whether names in that folder are compared without case (most Mac volumes).
    public static func validate(
        _ proposals: [RenameProposal],
        protected: ProtectedPaths,
        collisions: CollisionPolicy = .report,
        folderContents: @escaping (URL) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] },
        caseInsensitive: @escaping (URL) -> Bool = Validator.volumeIsCaseInsensitive
    ) -> [RenameProposal] {
        let keys = NameKeys(folderContents: folderContents, caseInsensitive: caseInsensitive)
        func key(_ folder: URL, _ name: String) -> String { keys.key(folder, name) }
        func existingKeys(in folder: URL) -> Set<String> { keys.existing(in: folder) }

        // A rejected proposal keeps its old name, which can block another proposal's target, so check
        // again until no new rejections appear. Errors are only ever added, so this ends.
        // Each proposal's folder and keys, worked out once: building them (URL standardizing,
        // Unicode normalization) is most of the cost on a large batch.
        var results = proposals
        let locations = locate(proposals)
        let folders = locations.map(\.folder)
        let sourceKeys = proposals.indices.map { key(folders[$0], proposals[$0].item.name) }
        let baseKeys = proposals.indices.map { key(folders[$0], proposals[$0].newName) }
        // With a collision policy, names and keys are worked out again every round from the pipeline's names.
        var names = proposals.map(\.newName)
        var targetKeys = baseKeys
        var added: [Int: String] = [:]
        // Protection depends only on the proposal and its folder, so it is checked once, not per pass.
        let rules = protectionRules(proposals, resolvedFolders: locations.map(\.resolved), protected: protected)
        var rejectedSomething = true
        while rejectedSomething {
            rejectedSomething = false
            let changing = results.indices.filter { results[$0].status == .ok }
            let changingSources = Set(changing.map { sourceKeys[$0] })
            let staying = Set(results.indices.filter { results[$0].status != .ok }.map { sourceKeys[$0] })
            if collisions != .report {
                for index in changing { (names[index], targetKeys[index], added[index]) = (proposals[index].newName, baseKeys[index], nil) }
                let lookup = CollisionResolver.Lookup(key: { key(folders[$0], $1) }, isTaken: { index, target in
                    (existingKeys(in: folders[index]).contains(target) && !changingSources.contains(target))
                        || staying.contains(target)
                })
                let fixes = CollisionResolver.resolve(changing, names: names, proposals: proposals, policy: collisions,
                                                      lookup: lookup)
                for (index, fix) in fixes {
                    (names[index], targetKeys[index], added[index]) = (fix.name, key(folders[index], fix.name), fix.added)
                }
            }
            var targetCounts: [String: [String]] = [:]
            for index in changing { targetCounts[targetKeys[index], default: []].append(results[index].item.name) }
            let nested = nestedItems(changing.map { results[$0] })

            for index in changing {
                let proposal = RenameProposal(item: results[index].item, newName: names[index], status: .ok)
                let targetKey = targetKeys[index]
                let taken = existingKeys(in: folders[index]).contains(targetKey) && !changingSources.contains(targetKey)
                let problem = problem(for: proposal, protectedBy: rules[index], nested: nested,
                                      sameTarget: (targetCounts[targetKey] ?? []).filter { $0 != proposal.item.name },
                                      taken: taken || staying.contains(targetKey))
                if let problem {
                    results[index].status = .error(problem)
                    rejectedSomething = true
                }
            }
        }

        return finished(results, names: names, added: added)
    }

    /// The proposals still `.ok` with their final names, distinguishers and warnings.
    private static func finished(_ results: [RenameProposal], names: [String], added: [Int: String]) -> [RenameProposal] {
        results.indices.map { index in
            let proposal = results[index]
            guard case .ok = proposal.status else { return proposal }
            return RenameProposal(item: proposal.item, newName: names[index], status: .ok,
                                  warnings: proposal.warnings + warnings(forNew: names[index], old: proposal.item.name),
                                  distinguisher: added[index])
        }
    }

    /// Why one proposal can't be renamed as part of this batch, or nil when it can.
    private static func problem(for proposal: RenameProposal, protectedBy rule: PathRule?,
                                nested: Set<URL>, sameTarget: [String], taken: Bool) -> String? {
        if let reason = FileOperations.invalidNameReason(proposal.newName) { return "Invalid name: \(reason)." }
        if let rule {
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

    /// Each proposal's folder, standardized and with symlinks resolved (for the protection check),
    /// worked out once per folder.
    private static func locate(_ proposals: [RenameProposal]) -> [(folder: URL, resolved: String)] {
        var located: [String: (folder: URL, resolved: String)] = [:]
        return proposals.map { proposal in
            var parent = (proposal.item.url.path as NSString).deletingLastPathComponent
            // A bridged NSString hashes and compares through slow Unicode normalization; a native one doesn't.
            parent.makeContiguousUTF8()
            if let known = located[parent] { return known }
            let location = (folder: folder(of: proposal), resolved: ProtectedPaths.resolvedFolder(of: proposal.item.url))
            located[parent] = location
            return location
        }
    }

    /// The protection rule against each proposal still to be checked (nil for the rest).
    private static func protectionRules(_ proposals: [RenameProposal], resolvedFolders: [String],
                                        protected: ProtectedPaths) -> [PathRule?] {
        proposals.indices.map { index in
            proposals[index].status == .ok
                ? protectionProblem(proposals[index], resolvedFolder: resolvedFolders[index], protected: protected) : nil
        }
    }

    /// The item and its new name are in the same folder, so it is resolved once for both. An invalid
    /// new name (with "/", or "..") is never resolved against the rules; `problem(for:)` refuses it.
    private static func protectionProblem(_ proposal: RenameProposal, resolvedFolder: String, protected: ProtectedPaths) -> PathRule? {
        let newNameRule = FileOperations.invalidNameReason(proposal.newName) == nil
            ? protected.protection(forName: proposal.newName, inResolvedFolder: resolvedFolder) : nil
        let rules = [protected.protection(forName: proposal.item.url.lastPathComponent, inResolvedFolder: resolvedFolder),
                     newNameRule].compactMap { $0 }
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

    private static func warnings(forNew newName: String, old: String) -> [String] {
        var warnings: [String] = []
        if newName.hasPrefix(".") && !old.hasPrefix(".") {
            warnings.append("The new name starts with a dot, so the file will be hidden in Finder.")
        }
        if newName.contains(":") {
            warnings.append("Finder shows “:” as “/”.")
        }
        return warnings
    }
}

/// Names as the file system compares them ("folder/name", case and Unicode folded as the volume does),
/// with each folder's case rule and contents looked up once.
final class NameKeys {
    private let folderContents: (URL) -> [String]
    private let caseInsensitive: (URL) -> Bool
    private var caseCache: [URL: Bool] = [:]
    private var contentsCache: [URL: Set<String>] = [:]

    init(folderContents: @escaping (URL) -> [String], caseInsensitive: @escaping (URL) -> Bool) {
        self.folderContents = folderContents
        self.caseInsensitive = caseInsensitive
    }

    func key(_ folder: URL, _ name: String) -> String {
        let insensitive = caseCache[folder] ?? caseInsensitive(folder)
        caseCache[folder] = insensitive
        // APFS compares names without regard to Unicode normalization, so NFC is always applied.
        let normalized = name.precomposedStringWithCanonicalMapping
        return folder.path + "/" + (insensitive ? normalized.lowercased() : normalized)
    }

    func existing(in folder: URL) -> Set<String> {
        if let cached = contentsCache[folder] { return cached }
        let keys = Set(folderContents(folder).map { key(folder, $0) })
        contentsCache[folder] = keys
        return keys
    }
}
