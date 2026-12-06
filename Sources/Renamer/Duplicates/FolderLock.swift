import SwiftUI
import DuplicateEngine

/// Locks a search folder: nothing in it is chosen for removal.
struct FolderLockButton: View {
    let folder: URL
    @Bindable var model: DuplicatesModel

    var body: some View {
        let locked = model.isLockedFolder(folder)
        Button {
            model.setLocked(folder, !locked)
        } label: {
            Image(systemName: locked ? "lock.fill" : "lock.open")
                .foregroundStyle(locked ? Color.accentColor : .secondary)
        }
        .buttonStyle(.borderless)
        .help(locked ? "Locked: nothing in this folder is removed. Click to unlock."
                     : "Lock this folder so nothing in it is removed, such as a backup or the originals")
        .accessibilityLabel(locked ? "Unlock \(folder.lastPathComponent)" : "Keep everything in \(folder.lastPathComponent)")
    }
}

extension DuplicatesModel {
    /// A file's folder for the results: with "between folders" on, the search folder's name first
    /// ("Backup ▸ 2019"), so the two sides are easy to tell apart.
    func folderLabel(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().path
        guard betweenFolders, searchedFolders.count > 1,
              let root = FolderScope(roots: searchedFolders).root(of: url) else { return parent }
        let rootPath = root.standardizedFileURL.path
        let relative = parent.count > rootPath.count ? String(parent.dropFirst(rootPath.count + 1)) : ""
        return relative.isEmpty ? root.lastPathComponent : "\(root.lastPathComponent) ▸ \(relative)"
    }
}
