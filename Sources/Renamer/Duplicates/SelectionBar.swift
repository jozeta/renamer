import SwiftUI
import AppKit
import DuplicateEngine

/// Under the duplicate results: the rules for which file to keep, what is chosen, and the removal buttons.
struct SelectionBar: View {
    @Bindable var model: DuplicatesModel
    let requestRemoval: (_ permanently: Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Picker("Keep", selection: primaryRule) {
                ForEach(SelectionRule.simple, id: \.self) { Text($0.title.replacingOccurrences(of: "Keep ", with: "")).tag($0) }
            }
            .fixedSize()
            .help("Which file of a group is kept when rules choose the rest")
            if let folders = preferredFolders {
                LGChip("In \(folders.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")) first", status: .neutral)
                    .help("Keep the file in \(folders.joined(separator: ", then ")) when a group has one there")
                Button { setPreferredFolders(nil) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Stop preferring that folder")
            }
            Button("Prefer Folder…", action: chooseFolder)
                .help("Keep the file inside a folder you choose, when a group has one there")
            Button("Apply to Identical Groups") { model.applyRules(to: nil) }
                .help("Choose every file but the kept one in each identical group. Likely-related groups are left alone.")
            Button("Clear") { model.clearSelection() }
                .disabled(model.shownSelection.isEmpty)
            Spacer(minLength: 8)
            Text(chosenSummary).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            Menu("More") {
                Button("Delete Permanently…", role: .destructive) { requestRemoval(true) }
            }
            .fixedSize()
            .disabled(model.shownSelection.isEmpty)
            Button("Move to Trash…") { requestRemoval(false) }
                .buttonStyle(.borderedProminent)
                .disabled(model.shownSelection.isEmpty)
                .help("Shows a summary first (⌘⌫)")
        }
        .disabled(model.isRemoving)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var chosenSummary: String {
        let count = model.shownSelection.count
        let hidden = model.hiddenSelectionCount
        let note = hidden == 0 ? "" : " · \(hidden) more in hidden groups, not removed"
        guard count > 0 else { return "Nothing chosen" + note }
        return "\(count) chosen · up to \(DuplicateGroup.bytes(model.selectedSize)) freed" + note
    }

    private var primaryRule: Binding<SelectionRule> {
        Binding(get: { model.rules.first { SelectionRule.simple.contains($0) } ?? .keepOldest },
                set: { rule in model.rules = model.rules.filter { !SelectionRule.simple.contains($0) } + [rule] })
    }

    private var preferredFolders: [String]? {
        for rule in model.rules { if case let .keepInFolders(folders) = rule { return folders } }
        return nil
    }

    private func setPreferredFolders(_ folders: [String]?) {
        let others = model.rules.filter { if case .keepInFolders = $0 { return false } else { return true } }
        model.rules = (folders.map { [SelectionRule.keepInFolders($0)] } ?? []) + others
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Prefer"
        panel.message = "Files inside this folder are kept when a group has one there."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setPreferredFolders((preferredFolders ?? []) + [url.path])
    }
}
