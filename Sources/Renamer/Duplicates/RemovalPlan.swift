import Foundation
import FileCore
import DuplicateEngine

/// The confirmation summary for removing duplicates.
struct RemovalPlan {
    struct Blocked: Identifiable {
        let item: FileItem
        let reason: String
        var id: URL { item.url }
    }

    /// The files that will be removed.
    let items: [FileItem]
    /// Selected files that can't be removed, with the reason.
    let blocked: [Blocked]
    /// Of `items`, those in no identical group: chosen by the user, not proven copies.
    let chosenNotIdentical: [FileItem]
    /// Groups with every file selected: nothing of them would be left.
    let wholeGroups: [DuplicateGroup]
    /// Total size of `items` ("up to": APFS clones share storage).
    let size: Int64

    var isEmpty: Bool { items.isEmpty }
}

extension DuplicatesModel {
    /// The chosen files in the groups shown: only these are removed.
    var shownSelection: Set<URL> {
        guard !selected.isEmpty else { return [] }
        return selected.intersection(visibleGroups.lazy.flatMap { $0.files.map(\.url) })
    }

    /// Chosen files only in groups a filter hides: they stay chosen, but aren't removed or counted.
    var hiddenSelectionCount: Int { selected.count - shownSelection.count }

    /// The shown chosen files' total size, each file once.
    var selectedSize: Int64 { Selection.size(of: shownSelection, in: visibleGroups) }

    /// Of these files, those on drives without a Trash (network and some external drives): they can
    /// only be deleted permanently. Checked off the main thread, each drive once.
    func filesWithoutTrash(_ items: [FileItem]) async -> [FileItem] {
        let check = trashCheck
        let without = await Task.detached(priority: .userInitiated) {
            FileOperations.withoutTrash(items.map(\.url), check: check)
        }.value
        return items.filter { without.contains($0.url) }
    }

    /// What removing the chosen files shown would do, for the confirmation summary.
    func removalPlan() -> RemovalPlan {
        let groups = visibleGroups
        let selected = shownSelection
        var byURL: [URL: FileItem] = [:]
        for group in groups { for file in group.files where selected.contains(file.url) { byURL[file.url] = file } }
        let chosen = byURL.values.sorted { $0.url.path < $1.url.path }
        let protected = settings.protectedPaths
        var items: [FileItem] = [], blocked: [RemovalPlan.Blocked] = []
        for item in chosen {
            let rule = protected.protection(for: item.url).flatMap { $0.kind == .deny ? $0 : nil }
                ?? protected.protectedDescendant(of: item.url)
            if let rule {
                blocked.append(RemovalPlan.Blocked(item: item, reason: FileOperationError.protected(rule).message))
            } else {
                items.append(item)
            }
        }
        let identical = Set(groups.filter { $0.kind == .identical }.flatMap { $0.files.map(\.url) })
        return RemovalPlan(items: items, blocked: blocked,
                           chosenNotIdentical: items.filter { !identical.contains($0.url) },
                           wholeGroups: groups.filter { group in group.files.allSatisfy { selected.contains($0.url) } },
                           size: items.reduce(0) { $0 + $1.size })
    }
}
