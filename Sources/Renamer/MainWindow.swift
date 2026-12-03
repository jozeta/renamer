import SwiftUI
import FileCore
import RenameEngine
import History
import DuplicateEngine

/// Sections in the sidebar, in order (⌘1, ⌘2, ⌘3).
enum AppSection: String, CaseIterable, Identifiable {
    case renamer, duplicates, history

    var id: String { rawValue }
    var title: String {
        switch self {
        case .renamer: "Renamer"
        case .duplicates: "Duplicates"
        case .history: "History"
        }
    }
    var symbol: String {
        switch self {
        case .renamer: "character.cursor.ibeam"
        case .duplicates: "square.on.square"
        case .history: "clock.arrow.circlepath"
        }
    }
}

struct MainWindow: View {
    let settings: AppSettings
    @State private var files: FileListModel
    @State private var history: HistoryModel
    @State private var renamer: RenamerModel
    @State private var duplicates: DuplicatesModel
    @State private var toasts = LGToastCenter()
    @State private var section: AppSection? = .renamer
    @State private var selection: Set<URL> = []
    @State private var showInspector = false
    @State private var renamePlan: RenamerModel.Plan?
    @State private var undoRequest: UndoRequest?
    @State private var restoreRequest: RestoreRequest?

    init(settings: AppSettings) {
        self.settings = settings
        let files = FileListModel()
        let history = HistoryModel(store: HistoryStore(), files: files)
        _files = State(initialValue: files)
        _history = State(initialValue: history)
        _renamer = State(initialValue: RenamerModel(files: files, settings: settings, history: history))
        _duplicates = State(initialValue: DuplicatesModel(files: files, settings: settings, history: history))
    }

    private var selectedItem: FileItem? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return files.items.first { $0.id == id }
    }

    var body: some View {
        handlingEvents(presentingSheets(layout))
    }

    private var layout: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $section) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
        } detail: {
            VStack(spacing: 0) {
                if let interrupted = history.unfinished.first {
                    RecoveryBanner(journal: interrupted, history: history, toasts: toasts)
                    Divider()
                }
                switch section ?? .renamer {
                case .renamer: renamerSection
                case .duplicates:
                    DuplicatesView(model: duplicates, settings: settings, renamerCount: files.items.count, toasts: toasts)
                case .history:
                    HistoryView(history: history, requestUndo: requestUndo, requestRestore: requestRestore)
                        .navigationTitle("History")
                }
            }
            // On the detail column, so its content ends above the bar instead of running under it.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                StatusBar(model: files, selectionCount: selection.count)
            }
        }
        .lgToasts(toasts)
        .frame(minWidth: 900, minHeight: 560)
    }

    private func presentingSheets(_ content: some View) -> some View {
        content
        .sheet(item: $renamePlan) { plan in
            RenameConfirmation(plan: plan, rename: { confirmRename(plan) }, cancel: { renamePlan = nil })
        }
        .sheet(item: $undoRequest) { request in
            UndoConfirmation(journal: request.journal, items: request.items,
                             undo: { confirmUndo(request) }, cancel: { undoRequest = nil })
        }
        .sheet(item: $restoreRequest) { request in
            RestoreConfirmation(request: request, restore: { confirmRestore(request) }, cancel: { restoreRequest = nil })
        }
    }

    private func handlingEvents(_ content: some View) -> some View {
        content
        .task {
            await history.prune(olderThan: settings.historyRetentionDays)
        }
        .onReceive(NotificationCenter.default.publisher(for: .showSectionCommand)) { note in
            if let raw = note.object as? String, let chosen = AppSection(rawValue: raw) { section = chosen }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleInspectorCommand)) { _ in
            showInspector.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .renameAllCommand)) { _ in prepareRename(selectedOnly: false) }
        .onReceive(NotificationCenter.default.publisher(for: .renameSelectedCommand)) { _ in prepareRename(selectedOnly: true) }
        .onReceive(NotificationCenter.default.publisher(for: .undoLastRenameCommand)) { _ in
            if let last = history.lastUndoableRename { requestUndo(last) }
        }
        .onChange(of: OpenQueue.shared.pending, initial: true) {
            let urls = OpenQueue.shared.drain()
            if !urls.isEmpty { files.add(urls, options: settings.scanOptions) }
        }
        .onChange(of: files.revision) { renamer.inputsChanged() }
        .onChange(of: settings.renameInputs) { renamer.inputsChanged() }
    }

    private var renamerSection: some View {
        FillingSplitView {
            PipelineEditor(model: renamer, settings: settings)
                .frame(minWidth: 280, idealWidth: 330, maxWidth: 480, maxHeight: .infinity)
            FileListView(model: files, renamer: renamer, settings: settings, selection: $selection)
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Renamer")
        .inspector(isPresented: $showInspector) {
            FileInspector(item: selectedItem, selectionCount: selection.count, settings: settings)
                .inspectorColumnWidth(min: 240, ideal: 280, max: 400)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { prepareRename(selectedOnly: true) } label: {
                    Label("Rename Selected…", systemImage: "checkmark.circle")
                }
                .disabled(selection.isEmpty || !renamer.canRename)
                .help(selection.isEmpty ? "Select rows to rename only those (⇧⌘R)" : "Rename the selected rows (⇧⌘R)")
                Button { prepareRename(selectedOnly: false) } label: {
                    Label("Rename All…", systemImage: "pencil")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!renamer.canRename)
                .help(renamer.canRename ? "Rename every changed row (⌘R)"
                      : "Nothing to rename: add files and steps that change their names.")
                Button { showInspector.toggle() } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help("Show or hide file details (⌥⌘I)")
            }
        }
    }

    private func prepareRename(selectedOnly: Bool) {
        guard section == .renamer, renamer.canRename, !(selectedOnly && selection.isEmpty) else { return }
        let chosen = selectedOnly ? selection : nil
        Task { renamePlan = await renamer.plan(selectedOnly: chosen) }
    }

    private func confirmRename(_ plan: RenamerModel.Plan) {
        renamePlan = nil
        Task {
            let outcome = await renamer.rename(plan)
            selection = []
            report(outcome, verb: "Renamed")
        }
    }

    /// Works out what would go back (off the main thread), then asks.
    private func requestUndo(_ journal: Journal) {
        Task { undoRequest = await history.undoPlan(for: journal) }
    }

    private func confirmUndo(_ request: UndoRequest) {
        undoRequest = nil
        Task { report(await history.undo(request), verb: "Moved back") }
    }

    /// Works out what would come back from the Trash (off the main thread), then asks.
    private func requestRestore(_ journal: Journal) {
        Task { restoreRequest = await history.restorePlan(for: journal) }
    }

    private func confirmRestore(_ request: RestoreRequest) {
        restoreRequest = nil
        Task {
            let outcome = await history.restore(request, protected: settings.protectedPaths)
            let files = outcome.done == 1 ? "1 file" : "\(outcome.done) files"
            if outcome.failures.isEmpty {
                toasts.show("Put \(files) back", type: .ok)
            } else {
                toasts.show("Put \(files) back; \(outcome.failures.count) stayed in the Trash", type: .bad,
                            description: outcome.failures.first?.message, duration: 0)
            }
        }
    }

    private func report(_ outcome: RenameOutcome, verb: String) {
        switch outcome.journal.state {
        case .done:
            let count = outcome.renamed == 1 ? "1 item" : "\(outcome.renamed) items"
            toasts.show("\(verb) \(count)", type: .ok,
                        description: outcome.journal.kind == .rename ? "Undo with ⌥⌘Z or in History." : nil)
        case .rolledBack:
            toasts.show("Nothing was renamed", type: .bad,
                        description: (outcome.failures.first.map { "\($0.message) " } ?? "") + "Every item is back at its old name.",
                        duration: 8)
        case .failed:
            toasts.show("Some items could not be put back", type: .bad,
                        description: "See History for where they are now.", duration: 0)
        case .running:
            break
        }
    }
}

/// An `HSplitView` exactly the size of the space it is given. On its own, HSplitView (AppKit underneath)
/// takes its content's ideal height, so an empty state shrinks it and a flexible pane makes it taller
/// than the window, pushing the content off screen.
struct FillingSplitView<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            HSplitView { content }
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

extension RenamerModel.Plan: Identifiable {
    var id: [URL] { changes.map(\.id) + skipped.map(\.id) }
}

extension AppSettings {
    /// The settings that change the preview.
    var renameInputs: [String] {
        [extensionPolicy.rawValue, String(numberPadding), dateFormat, String(protectedRules.hashValue)]
    }
}
