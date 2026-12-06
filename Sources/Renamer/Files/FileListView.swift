import SwiftUI
import AppKit
import FileCore
import RenameEngine

/// The added files and the rename preview: add by drop or ⌘O, sort, filter, select, remove from the
/// list (never from disk). Each row shows the current name, the new name and why it can't be renamed.
struct FileListView: View {
    @Bindable var model: FileListModel
    let renamer: RenamerModel
    let settings: AppSettings
    @Binding var selection: Set<URL>
    @State private var sortOrder = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)]
    @State private var filter = PreviewFilter.all
    /// Filtered and sorted off the main thread when the list is large (never in `body`).
    @State private var rows = VisibleRows()

    /// What the rows depend on; when any of it changes, the rows are worked out again.
    private struct RowInputs: Equatable {
        let files: Int
        let preview: Int
        let filter: PreviewFilter
        let sort: [KeyPathComparator<FileItem>]
    }

    private var rowInputs: RowInputs {
        RowInputs(files: model.revision, preview: renamer.previewRevision, filter: filter, sort: sortOrder)
    }

    private func updateRows() {
        rows.update(items: model.items, proposals: filter == .all ? [:] : renamer.proposalByID, filter: filter, sort: sortOrder)
    }

    private var extensionSort: KeyPathComparator<FileItem> {
        KeyPathComparator(\FileItem.self, comparator: ExtensionComparator(policy: settings.extensionPolicy))
    }

    var body: some View {
        Group {
            if model.items.isEmpty {
                emptyState
            } else {
                VStack(spacing: 0) {
                    summary
                    Divider()
                    table
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            model.add(files, options: settings.scanOptions)
            return !files.isEmpty
        }
        .toolbar {
            ToolbarItemGroup {
                Button(action: chooseFiles) { Label("Add Files…", systemImage: "plus") }
                    .help("Add files or folders (⌘O)")
                Button(action: removeSelected) { Label("Remove from List", systemImage: "minus") }
                    .help("Remove the selected rows from the list. Files on disk are not touched.")
                    .disabled(selection.isEmpty)
                Button(action: clear) { Label("Clear List", systemImage: "xmark.circle") }
                    .help("Remove all rows from the list. Files on disk are not touched.")
                    .disabled(model.items.isEmpty && !model.isScanning)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addFilesCommand)) { _ in chooseFiles() }
        .onChange(of: rowInputs, initial: true) { updateRows() }
    }

    @ViewBuilder private var emptyState: some View {
        if model.isScanning {
            LGStateView(.loading, title: "Scanning…")
        } else {
            LGStateView(.empty, title: "No files yet",
                        message: "Drop files or folders here, or choose Add Files…",
                        actionTitle: "Add Files…", action: chooseFiles)
        }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $filter) {
                ForEach(PreviewFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Spacer()
            if renamer.isComputing { ProgressView().controlSize(.small).accessibilityLabel("Updating the preview") }
            Text("\(renamer.counts.changed) to rename · \(renamer.counts.unchanged) unchanged")
                .monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            if renamer.counts.errors > 0 { LGChip("\(renamer.counts.errors) can't be renamed", status: .bad).fixedSize() }
            if renamer.counts.warnings > 0 { LGChip("\(renamer.counts.warnings) with warnings", status: .warn).fixedSize() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var table: some View {
        Table(rows.items, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Original", value: \.name, comparator: .localizedStandard) { item in
                Label {
                    OriginalNameCell(item: item, proposal: renamer.proposalByID[item.id])
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable().frame(width: 16, height: 16)
                }
                .help(item.url.path)
            }
            .width(min: 140, ideal: 220)
            TableColumn("New Name") { item in
                NewNameCell(item: item, proposal: renamer.proposalByID[item.id])
            }
            .width(min: 140, ideal: 220)
            TableColumn("Extension", sortUsing: extensionSort) { item in
                Text(item.nameParts(settings.extensionPolicy).ext).foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 70)
            TableColumn("Size", value: \.size) { item in
                Text(item.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Created", value: \.createdForSort) { item in
                DateCell(date: item.created)
            }
            .width(min: 100, ideal: 130)
            TableColumn("Modified", value: \.modifiedForSort) { item in
                DateCell(date: item.modified)
            }
            .width(min: 100, ideal: 130)
            TableColumn("Status") { item in
                StatusChips(item: item, protected: settings.protectedPaths, proposal: renamer.proposalByID[item.id])
            }
            .width(min: 90, ideal: 150)
        }
        .onDeleteCommand(perform: removeSelected)
        .quickLook({ selectedItems }, selection: selection)
        .contextMenu(forSelectionType: URL.self) { ids in
            Button("Quick Look") { QuickLook.shared.toggle { rows.items.filter { ids.contains($0.url) } } }
                .disabled(ids.isEmpty)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(ids)) }
            Button("Remove from List") { model.remove(ids); selection.subtract(ids) }
        }
    }

    /// The selected rows in list order.
    private var selectedItems: [FileItem] { selection.isEmpty ? [] : rows.items.filter { selection.contains($0.url) } }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose files or folders. Folders are scanned with the options in Settings → Scanning."
        guard panel.runModal() == .OK else { return }
        model.add(panel.urls, options: settings.scanOptions)
    }

    private func removeSelected() {
        model.remove(selection)
        selection = []
    }

    private func clear() {
        model.clear()
        selection = []
    }
}

private struct DateCell: View {
    let date: Date?
    var body: some View {
        if let date {
            Text(date, format: .dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
                .monospacedDigit().foregroundStyle(.secondary)
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

struct StatusChips: View {
    let item: FileItem
    let protected: ProtectedPaths
    var proposal: RenameProposal?

    var body: some View {
        HStack(spacing: 4) {
            if case .error(let message) = proposal?.status {
                LGChip("Can't rename", status: .bad)
                    .help(message)
                    .accessibilityLabel("Can't rename: \(message)")
            } else if let warnings = proposal?.warnings, !warnings.isEmpty {
                LGChip("Warning", status: .warn)
                    .help(warnings.joined(separator: "\n"))
                    .accessibilityLabel("Warning: \(warnings.joined(separator: " "))")
            }
            if protected.isProtected(item.url), proposal?.isError != true {
                LGChip("Protected", status: .bad)
            } else if !item.isWritable {
                LGChip("Read-only", status: .warn)
            }
            if item.isCloudPlaceholder { LGChip("Not on this Mac") }
            if item.isSymlink { LGChip("Link") }
        }
    }
}

/// Sorts by the extension as shown, which depends on the Extension setting.
struct ExtensionComparator: SortComparator, Hashable {
    var policy: ExtensionPolicy
    var order: SortOrder = .forward

    func compare(_ lhs: FileItem, _ rhs: FileItem) -> ComparisonResult {
        let result = lhs.nameParts(policy).ext.localizedStandardCompare(rhs.nameParts(policy).ext)
        return order == .forward ? result : result.reversed
    }
}

private extension ComparisonResult {
    var reversed: ComparisonResult {
        switch self {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }
}

/// Which rows the preview shows.
enum PreviewFilter: String, CaseIterable, Identifiable {
    case all, changed, problems
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .changed: "Changed"
        case .problems: "Problems"
        }
    }

    func includes(_ proposal: RenameProposal?) -> Bool {
        guard let proposal else { return self == .all }
        switch self {
        case .all: return true
        case .changed: return proposal.status == .ok
        case .problems: return proposal.isError || !proposal.warnings.isEmpty
        }
    }
}

extension RenameProposal {
    var isError: Bool {
        if case .error = status { return true }
        return false
    }
}

/// The current name, with the parts the rename removes struck through.
private struct OriginalNameCell: View {
    let item: FileItem
    let proposal: RenameProposal?

    var body: some View {
        if let proposal, proposal.status == .ok {
            Text(NameHighlight.original(NameDiff.between(item.name, proposal.newName)))
                .lineLimit(1).truncationMode(.middle)
        } else {
            Text(item.name).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// The new name, with added parts in the accent colour. Unchanged and failing rows are dimmed.
private struct NewNameCell: View {
    let item: FileItem
    let proposal: RenameProposal?

    var body: some View {
        if let proposal {
            switch proposal.status {
            case .ok:
                HStack(spacing: 4) {
                    Text(NameHighlight.new(NameDiff.between(item.name, proposal.newName)))
                        .lineLimit(1).truncationMode(.middle)
                    if let added = proposal.distinguisher {
                        Image(systemName: "number.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Added “\(added)” so the name doesn't collide")
                    }
                }
                .help(proposal.distinguisher.map {
                    "\(proposal.newName)\nAnother file gets the same name, or it is already taken, so “\($0)” was added."
                } ?? proposal.newName)
            case .unchanged:
                Text(proposal.newName).lineLimit(1).truncationMode(.middle).foregroundStyle(.tertiary)
                    .accessibilityLabel("\(proposal.newName), unchanged")
            case .error(let message):
                Text(proposal.newName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(message)
            }
        } else {
            Text("…").foregroundStyle(.tertiary).accessibilityLabel("Preview pending")
        }
    }
}

/// Colours for a name diff: removed text struck through in red, added text in the accent colour.
enum NameHighlight {
    static func original(_ diff: NameDiff) -> AttributedString {
        var text = AttributedString()
        for part in diff.parts {
            switch part {
            case .same(let value): text += AttributedString(value)
            case .removed(let value):
                var removed = AttributedString(value)
                removed.strikethroughStyle = .single
                removed.foregroundColor = .red
                removed.backgroundColor = Color.red.opacity(0.12)
                text += removed
            case .added: continue
            }
        }
        return text
    }

    static func new(_ diff: NameDiff) -> AttributedString {
        var text = AttributedString()
        for part in diff.parts {
            switch part {
            case .same(let value): text += AttributedString(value)
            case .added(let value):
                var added = AttributedString(value)
                added.foregroundColor = .accentColor
                added.backgroundColor = Color.accentColor.opacity(0.14)
                text += added
            case .removed: continue
            }
        }
        return text
    }
}

extension FileItem {
    var createdForSort: Date { created ?? .distantPast }
    var modifiedForSort: Date { modified ?? .distantPast }
}

extension Notification.Name {
    static let addFilesCommand = Notification.Name("renamer.addFiles")
    static let toggleInspectorCommand = Notification.Name("renamer.toggleInspector")
    static let renameAllCommand = Notification.Name("renamer.renameAll")
    static let renameSelectedCommand = Notification.Name("renamer.renameSelected")
    static let undoLastRenameCommand = Notification.Name("renamer.undoLastRename")
    /// `object` is the `AppSection` raw value.
    static let showSectionCommand = Notification.Name("renamer.showSection")
    static let trashDuplicatesCommand = Notification.Name("renamer.trashDuplicates")
    static let deleteDuplicatesCommand = Notification.Name("renamer.deleteDuplicates")
}
