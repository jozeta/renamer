import SwiftUI
import AppKit
import History

/// Every operation, newest first, with what changed and an Undo that previews first.
struct HistoryView: View {
    let history: HistoryModel
    let requestUndo: (Journal) -> Void
    let requestRestore: (Journal) -> Void
    @State private var selection: UUID?

    private var selected: Journal? { history.journals.first { $0.id == selection } }

    var body: some View {
        Group {
            if history.journals.isEmpty {
                LGStateView(.empty, title: "No operations yet",
                            message: "Renames, undos and removed duplicates are listed here, so you can see what changed "
                                + "and undo or restore it.")
            } else {
                FillingSplitView {
                    List(history.journals, selection: $selection) { journal in
                        JournalRow(journal: journal, undone: undoneLabel(journal)).tag(journal.id)
                    }
                    .frame(minWidth: 240, idealWidth: 300, maxWidth: 420, maxHeight: .infinity)
                    detail.frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            if history.unreadableCount > 0 {
                Label("\(history.unreadableCount) history file(s) could not be read and are not shown.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary).padding(8)
            }
        }
        .task { await history.reload() }
    }

    /// What reversed this operation, if anything: "Undone" for renames, "Restored" for the Trash.
    private func undoneLabel(_ journal: Journal) -> String? {
        if journal.kind == .trash { return journal.restoreLabel }
        return history.isUndone(journal) ? "Undone" : nil
    }

    @ViewBuilder private var detail: some View {
        if let journal = selected, journal.kind.isRemoval {
            RemovalDetail(journal: journal, canRestore: history.canRestore(journal), busy: history.isWorking,
                          restore: { requestRestore(journal) })
        } else if let journal = selected {
            JournalDetail(journal: journal, canUndo: history.canUndo(journal), undone: history.isUndone(journal),
                          interrupted: history.isInterrupted(journal), busy: history.isWorking,
                          undo: { requestUndo(journal) })
        } else {
            LGStateView(.empty, title: "Select an operation", message: "Its files and what happened to them are shown here.")
        }
    }
}

extension Journal {
    var title: String {
        switch kind {
        case .rename: entries.count == 1 ? "Renamed 1 item" : "Renamed \(entries.count) items"
        case .undo: entries.count == 1 ? "Undo: moved 1 item back" : "Undo: moved \(entries.count) items back"
        case .trash: removalTitle("Moved %@ to the Trash")
        case .permanentDelete: removalTitle("Deleted %@ permanently")
        case .restore: removalTitle("Restored %@ from the Trash")
        }
    }

    /// "Moved 3 files …", or "Moved 2 of 3 files …" when some of the planned files weren't handled.
    private func removalTitle(_ format: String) -> String {
        let planned = removals?.count ?? 0, done = completedRemovals
        let files = planned == 1 ? "1 file" : "\(planned) files"
        return format.replacingOccurrences(of: "%@", with: done == planned ? files : "\(done) of \(files)")
    }

    /// For a trash operation: whether its files came back ("Restored", "Partly restored"), or nil.
    var restoreLabel: String? {
        guard kind == .trash, restoredCount > 0 else { return nil }
        return restoredCount < completedRemovals ? "Partly restored" : "Restored"
    }

    var stateChip: (String, LGChip.Status) {
        switch state {
        case .done: ("Done", .ok)
        case .rolledBack: ("Rolled back", .warn)
        case .failed: needsAttention ? ("Needs attention", .bad) : ("Failed", .warn)
        case .running: ("Interrupted", .bad)
        }
    }
}

private struct JournalRow: View {
    let journal: Journal
    let undone: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(journal.title).fontWeight(.medium)
                Spacer()
                let chip = undone.map { ($0, LGChip.Status.neutral) } ?? journal.stateChip
                LGChip(chip.0, status: chip.1)
            }
            Text(journal.created, format: .dateTime.year().month().day().hour().minute().second())
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct JournalDetail: View {
    let journal: Journal
    let canUndo: Bool
    let undone: Bool
    let interrupted: Bool
    let busy: Bool
    let undo: () -> Void

    private struct Row: Identifiable {
        let id: Int
        let old: String
        let new: String
        let folder: String
    }

    private var rows: [Row] {
        journal.entries.enumerated().map { index, entry in
            Row(id: index, old: (entry.original as NSString).lastPathComponent,
                new: (entry.final as NSString).lastPathComponent,
                folder: (entry.original as NSString).deletingLastPathComponent)
        }
    }

    private var undoHelp: String {
        UndoHelp.text(state: journal.state, undone: undone, canUndo: canUndo, interrupted: interrupted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(journal.title).font(.title3.bold())
                    Text(journal.created.formatted(date: .complete, time: .standard)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Undo…", action: undo)
                    .disabled(!canUndo || busy)
                    .help(undoHelp)
            }
            FailureList(failures: journal.failures)
            Table(rows) {
                TableColumn("Old Name") { Text($0.old).lineLimit(1).truncationMode(.middle) }
                TableColumn("New Name") { Text($0.new).lineLimit(1).truncationMode(.middle) }
                TableColumn("Folder") { row in
                    Text(row.folder).lineLimit(1).truncationMode(.head).foregroundStyle(.secondary).help(row.folder)
                }
            }
        }
        .padding(12)
    }
}

/// The files a removal or restore failed for, with the reason.
private struct FailureList: View {
    let failures: [JournalFailure]

    var body: some View {
        if !failures.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(failures.enumerated()), id: \.offset) { _, failure in
                    Label {
                        Text("\((failure.path as NSString).lastPathComponent): \(failure.message)")
                    } icon: {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                    .help(failure.path)
                }
            }
            .padding(8)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// A trash, permanent delete or restore: each file and where it is now.
private struct RemovalDetail: View {
    let journal: Journal
    let canRestore: Bool
    let busy: Bool
    let restore: () -> Void

    private struct Row: Identifiable {
        let id: Int
        let name: String
        let folder: String
        let status: String
        let location: String?
    }

    private var rows: [Row] {
        (journal.removals ?? []).enumerated().map { index, entry in
            Row(id: index, name: (entry.original as NSString).lastPathComponent,
                folder: (entry.original as NSString).deletingLastPathComponent,
                status: Self.status(entry, kind: journal.kind), location: entry.trashed)
        }
    }

    static func status(_ entry: RemovalEntry, kind: Journal.Kind) -> String {
        switch kind {
        case .restore: entry.restored ? "Put back" : "Stayed in the Trash"
        case .permanentDelete: entry.removed ? "Deleted" : "Left as it is"
        default: entry.restored ? "Put back" : entry.trashed != nil ? "In the Trash" : "Left as it is"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(journal.title).font(.title3.bold())
                    Text(journal.created.formatted(date: .complete, time: .standard)).foregroundStyle(.secondary)
                }
                Spacer()
                switch journal.kind {
                case .trash:
                    Button("Restore…", action: restore)
                        .disabled(!canRestore || busy)
                        .help(canRestore ? "Shows what would go back before anything moves."
                              : "Every file of this operation is back, or never reached the Trash.")
                case .permanentDelete:
                    Label("Deleted permanently. This can't be undone.", systemImage: "exclamationmark.octagon")
                        .foregroundStyle(.secondary)
                default:
                    EmptyView()
                }
            }
            if journal.state == .running {
                Text("The app stopped during this operation. The files listed as in the Trash got there; the rest were "
                     + "left as they are.")
                    .foregroundStyle(.secondary)
            }
            FailureList(failures: journal.failures)
            Table(rows) {
                TableColumn("Name") { Text($0.name).lineLimit(1).truncationMode(.middle) }
                TableColumn("Folder") { row in
                    Text(row.folder).lineLimit(1).truncationMode(.head).foregroundStyle(.secondary).help(row.folder)
                }
                TableColumn("Now") { row in
                    Text(row.status).help(row.location.map { "In the Trash as \($0)" } ?? row.status)
                }
                .width(min: 90, ideal: 130)
            }
        }
        .padding(12)
    }
}

/// The Undo button's help text for an operation.
enum UndoHelp {
    /// `interrupted`: running, but started before this launch, so it will never finish by itself.
    static func text(state: Journal.State, undone: Bool, canUndo: Bool, interrupted: Bool = false) -> String {
        if undone { return "This operation has already been undone." }
        switch state {
        case .running where interrupted:
            return "This operation stopped part way. Roll it back or finish it with the banner at the top of the window."
        case .running: return "This operation is still running. Undo is possible once it has finished."
        case .rolledBack: return "This operation stopped and every item was put back, so there is nothing to undo."
        case .done, .failed: break
        }
        if !canUndo { return "Nothing from this operation is at its new name, so there is nothing to undo." }
        if state == .failed { return "Moves the items left at their new names back. Shows them first." }
        return "Shows what would go back before anything moves."
    }
}

/// Shown at the top of the window when the app stopped in the middle of a rename.
struct RecoveryBanner: View {
    let journal: Journal
    let history: HistoryModel
    let toasts: LGToastCenter
    @State private var showDetails = false

    private var moved: Int { journal.completedPhase1.union(journal.completedPhase2).count }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2).foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("A rename was interrupted").font(.headline)
                Text("renamer stopped while renaming \(journal.entries.count) items; \(moved) are not at their old name. "
                     + "Roll back puts every item back as it was.")
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("Show Details") { showDetails = true }
                .popover(isPresented: $showDetails) { details }
            Button("Finish") { run(finish: true) }
                .help("Complete the rename: every item gets its new name.")
            Button("Roll Back") { run(finish: false) }
                .buttonStyle(.borderedProminent)
                .help("Recommended: every item goes back to its old name.")
        }
        .disabled(history.isWorking)
        .padding(12)
        .background(Color.orange.opacity(0.12))
        .accessibilityElement(children: .contain)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Where each item is now").font(.headline)
            List(Array(journal.entries.enumerated()), id: \.offset) { index, entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text((journal.currentPath(of: index) as NSString).lastPathComponent).lineLimit(1)
                    Text("was \((entry.original as NSString).lastPathComponent), to be \((entry.final as NSString).lastPathComponent)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 420, height: 260)
        }
        .padding(12)
    }

    private func run(finish: Bool) {
        Task {
            let result = finish ? await history.finish(journal) : await history.rollBack(journal)
            switch result.state {
            case .done: toasts.show("The interrupted rename is finished", type: .ok)
            case .rolledBack: toasts.show("Every item is back at its old name", type: .ok)
            default:
                toasts.show("Some items could not be put right", type: .bad,
                            description: "See History for the list.", duration: 0)
            }
        }
    }
}
