import Foundation
import FileCore
import DuplicateEngine

// MARK: "Not duplicates"

extension DuplicatesModel {
    /// Application Support/renamer/ignored-matches.json.
    static var defaultIgnoredFile: AppDataFile? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.map {
            AppDataFile(url: $0.appendingPathComponent("renamer/ignored-matches.json"), maximumSize: IgnoredMatches.maximumFileSize)
        }
    }

    /// Marks every match in the group as not duplicates: the group goes, now and in later searches.
    func dismiss(_ group: DuplicateGroup) {
        unchoose(group.files.map(\.url))
        ignore(IgnoredMatch(group: group))
    }

    /// Marks one file as not a duplicate of the group's other files: it leaves the group.
    func dismiss(_ file: URL, in group: DuplicateGroup) {
        unchoose([file])
        ignore(IgnoredMatch(file: file, in: group))
    }

    /// Takes decisions off the list, so those matches show again (in this result too).
    func forgetIgnored(_ entries: Set<IgnoredMatch>) {
        ignored.remove(entries)
        saveIgnored()
        refreshShown()
    }

    func forgetAllIgnored() {
        ignored.removeAll()
        saveIgnored()
        refreshShown()
    }

    private func ignore(_ match: IgnoredMatch) {
        guard ignored.add(match) else {
            ignoredWarning = "That group is too large to remember as not duplicates (more than "
                + "\(IgnoredMatches.maximumPaths.formatted()) files)."
            return
        }
        saveIgnored()
        refreshShown()
    }

    /// Reads the saved list off the main thread. A damaged or oversized file is left alone (not
    /// overwritten until the list changes) and reported once.
    func loadIgnored() {
        guard let file = ignoredFile else { return }
        loadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> (IgnoredMatches?, String?) in
                switch file.load() {
                case .success(nil): return (IgnoredMatches(), nil)
                case let .success(data?):
                    guard let decoded = IgnoredMatches.decode(data) else {
                        return (nil, "The list of matches marked as not duplicates couldn't be read, so it isn't used.")
                    }
                    return (decoded, nil)
                case let .failure(error):
                    return (nil, "The list of matches marked as not duplicates couldn't be read: \(error.message)")
                }
            }.value
            guard let self else { return }
            if var list = loaded.0 {
                // Saved decisions are older than any made while they loaded.
                list.merge(self.ignored.entries)
                self.ignored = list
                self.refreshShown()
            }
            self.ignoredWarning = loaded.1
        }
    }

    /// Saves the list off the main thread, one save after another.
    private func saveIgnored() {
        guard let file = ignoredFile else { return }
        let list = ignored
        let previous = saveTask
        saveTask = Task { [weak self] in
            await previous?.value
            let failure = await Task.detached(priority: .utility) { () -> String? in
                do throws(UserFileError) {
                    try file.save(list.encoded())
                    return nil
                } catch {
                    return error.message
                }
            }.value
            if let failure { self?.ignoredWarning = "The list of matches marked as not duplicates couldn't be saved: \(failure)" }
        }
    }

    func settleLoad() async { await loadTask?.value }

    func settleSaves() async {
        while let current = saveTask {
            await current.value
            if saveTask == current { return }
        }
    }
}
