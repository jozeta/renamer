import Foundation
import FileCore
import DuplicateEngine

// MARK: Locks and results filters that split groups

extension DuplicatesModel {
    /// Whether a file may never be chosen: it is in a locked folder or protected (Settings, or inside
    /// a library such as Photos or Lightroom).
    func isLocked(_ url: URL) -> Bool { lockReason(url) != nil }

    /// Why a file is locked, for its tooltip; nil when it isn't.
    func lockReason(_ url: URL) -> String? {
        if !lockedPrefixes.isEmpty {
            let path = url.path
            if let prefix = lockedPrefixes.first(where: { path.hasPrefix($0) }) {
                return "In “\((prefix.dropLast() as NSString).lastPathComponent)”, which you locked: nothing in it is removed."
            }
        }
        return protectedReasons[url]
    }

    /// Locks or unlocks a folder. Locking takes its files out of the selection at once; unlocking
    /// chooses nothing new (Apply Rules does).
    func setLocked(_ folder: URL, _ locked: Bool) {
        if locked { lockedFolders.insert(folder) } else { lockedFolders.remove(folder) }
        lockedPrefixes = lockedFolders.map { folder in
            let path = folder.standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
        if locked { unchooseLocked() }
    }

    func isLockedFolder(_ folder: URL) -> Bool { lockedFolders.contains(folder) }

    /// Works the shown groups out again after a results filter changed.
    func refreshShown() {
        guard let result else { return }
        shownGeneration += 1
        let current = shownGeneration
        let previous = shownTask
        shownTask = Task { [weak self] in
            await previous?.value
            guard let self, self.shownGeneration == current else { return }
            let shown = await self.shown(of: result)
            guard self.shownGeneration == current, self.result.map({ $0.groups.map(\.id) }) == result.groups.map(\.id) else {
                return
            }
            self.apply(shown)
            // Files chosen in groups that are no longer shown stay chosen, but aren't removed (see
            // `shownSelection`).
        }
    }

    /// Waits until the shown groups match the current filters.
    func settleShown() async {
        while let current = shownTask {
            await current.value
            if shownTask == current { return }
        }
    }

    /// The groups to show, worked out off the main thread with what the filters and locks need.
    struct Shown: Sendable {
        let groups: [DuplicateGroup]
        let kinds: [UUID: Set<FileKind>]
        let protected: [URL: String]
        let hiddenByIgnore: Int
    }

    func shown(of result: DuplicateResult) async -> Shown {
        let scope = betweenFolders && searchedFolders.count > 1 ? FolderScope(roots: searchedFolders) : nil
        let paths = settings.protectedPaths
        let ignored = ignored
        return await Task.detached(priority: .userInitiated) {
            let (unignored, hidden) = ignored.apply(to: result.groups)
            let groups = scope?.betweenFolders(unignored) ?? unignored
            var protected: [URL: String] = [:]
            for group in groups {
                for file in group.files where protected[file.url] == nil {
                    if let rule = paths.protection(for: file.url), rule.kind == .deny {
                        protected[file.url] = "Protected by “\(rule.path)”: it can't be removed."
                    }
                }
            }
            return Shown(groups: groups, kinds: Self.kinds(in: groups), protected: protected, hiddenByIgnore: hidden)
        }.value
    }

    func apply(_ shown: Shown) {
        shownGroups = shown.groups
        groupKinds = shown.kinds
        protectedReasons = shown.protected
        hiddenByIgnore = shown.hiddenByIgnore
    }
}
