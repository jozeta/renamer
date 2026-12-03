import SwiftUI
import FileCore

/// Sections in the sidebar. Only sections that work are listed; Duplicates and History arrive later.
enum AppSection: String, CaseIterable, Identifiable {
    case renamer

    var id: String { rawValue }
    var title: String {
        switch self {
        case .renamer: "Renamer"
        }
    }
    var symbol: String {
        switch self {
        case .renamer: "character.cursor.ibeam"
        }
    }
}

struct MainWindow: View {
    let settings: AppSettings
    @State private var model = FileListModel()
    @State private var section: AppSection? = .renamer
    @State private var selection: Set<URL> = []
    @State private var showInspector = false

    private var selectedItem: FileItem? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return model.items.first { $0.id == id }
    }

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $section) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
        } detail: {
            FileListView(model: model, settings: settings, selection: $selection)
                .navigationTitle("Renamer")
                .inspector(isPresented: $showInspector) {
                    FileInspector(item: selectedItem, selectionCount: selection.count, settings: settings)
                        .inspectorColumnWidth(min: 240, ideal: 280, max: 400)
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showInspector.toggle() } label: {
                            Label("Inspector", systemImage: "sidebar.trailing")
                        }
                        .help("Show or hide file details (⌥⌘I)")
                    }
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusBar(model: model, selectionCount: selection.count)
        }
        .frame(minWidth: 900, minHeight: 560)
        .onReceive(NotificationCenter.default.publisher(for: .toggleInspectorCommand)) { _ in
            showInspector.toggle()
        }
        .onChange(of: OpenQueue.shared.pending, initial: true) {
            let urls = OpenQueue.shared.drain()
            if !urls.isEmpty { model.add(urls, options: settings.scanOptions) }
        }
    }
}
