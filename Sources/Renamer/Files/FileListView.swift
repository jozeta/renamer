import SwiftUI
import AppKit
import FileCore

/// The list of added files: add by drop or ⌘O, sort, select, remove from the list (never from disk).
struct FileListView: View {
    @Bindable var model: FileListModel
    let settings: AppSettings
    @Binding var selection: Set<URL>
    @State private var sortOrder = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)]

    private var sortedItems: [FileItem] { model.items.sorted(using: sortOrder) }
    private var extensionSort: KeyPathComparator<FileItem> {
        KeyPathComparator(\FileItem.self, comparator: ExtensionComparator(policy: settings.extensionPolicy))
    }

    var body: some View {
        Group {
            if model.items.isEmpty {
                emptyState
            } else {
                table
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

    private var table: some View {
        Table(sortedItems, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { item in
                Label {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable().frame(width: 16, height: 16)
                }
                .help(item.url.path)
            }
            .width(min: 160, ideal: 300)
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
            .width(min: 100, ideal: 140)
            TableColumn("Modified", value: \.modifiedForSort) { item in
                DateCell(date: item.modified)
            }
            .width(min: 100, ideal: 140)
            TableColumn("Status") { item in
                StatusChips(item: item, protected: settings.protectedPaths)
            }
            .width(min: 80, ideal: 140)
        }
        .onDeleteCommand(perform: removeSelected)
        .contextMenu(forSelectionType: URL.self) { ids in
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(ids)) }
            Button("Remove from List") { model.remove(ids); selection.subtract(ids) }
        }
    }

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

    var body: some View {
        HStack(spacing: 4) {
            if protected.isProtected(item.url) {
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

extension FileItem {
    var createdForSort: Date { created ?? .distantPast }
    var modifiedForSort: Date { modified ?? .distantPast }
}

extension Notification.Name {
    static let addFilesCommand = Notification.Name("renamer.addFiles")
    static let toggleInspectorCommand = Notification.Name("renamer.toggleInspector")
}
