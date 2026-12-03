import SwiftUI
import RenameEngine
import History

/// The summary shown before anything is renamed: every change, and every row left out with its reason.
struct RenameConfirmation: View {
    let plan: RenamerModel.Plan
    let rename: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plan.changes.count == 1 ? "Rename 1 item?" : "Rename \(plan.changes.count) items?")
                .font(.title2.bold())
            Text("Every item first gets a temporary name, then its new name. If any move fails, "
                 + "every item goes back to its old name. You can undo the rename in History.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                Section("Changes (\(plan.changes.count))") {
                    ForEach(plan.changes) { proposal in
                        ChangeRow(old: proposal.item.name, new: proposal.newName,
                                  folder: proposal.item.url.deletingLastPathComponent().path)
                    }
                }
                if !plan.skipped.isEmpty {
                    Section("Not renamed (\(plan.skipped.count))") {
                        ForEach(plan.skipped) { proposal in
                            SkippedRow(name: proposal.item.name, reason: proposal.reason)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 240)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(plan.changes.count == 1 ? "Rename 1 Item" : "Rename \(plan.changes.count) Items", action: rename)
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan.changes.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 440, idealHeight: 520)
    }
}

/// What undoing an operation would move back, and the items that can't go back.
struct UndoConfirmation: View {
    let journal: Journal
    let items: [UndoItem]
    let undo: () -> Void
    let cancel: () -> Void

    private var possible: [UndoItem] { items.filter { $0.problem == nil } }
    private var blocked: [UndoItem] { items.filter { $0.problem != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(possible.count == 1 ? "Undo: rename 1 item back?" : "Undo: rename \(possible.count) items back?")
                .font(.title2.bold())
            Text("Items go back to the names they had before \(journal.created.formatted(date: .abbreviated, time: .shortened)). "
                 + "Items that were moved or deleted since, or whose old name is taken, are left as they are.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                Section("Back to the old name (\(possible.count))") {
                    ForEach(possible, id: \.current) { item in
                        ChangeRow(old: name(item.current), new: name(item.restoreTo),
                                  folder: (item.current as NSString).deletingLastPathComponent)
                    }
                }
                if !blocked.isEmpty {
                    Section("Can't go back (\(blocked.count))") {
                        ForEach(blocked, id: \.current) { item in
                            SkippedRow(name: name(item.current), reason: item.problem ?? "")
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 240)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Undo", action: undo)
                    .keyboardShortcut(.defaultAction)
                    .disabled(possible.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 440, idealHeight: 520)
    }

    private func name(_ path: String) -> String { (path as NSString).lastPathComponent }
}

struct ChangeRow: View {
    let old: String
    let new: String
    let folder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(old).lineLimit(1).truncationMode(.middle)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("becomes")
                Text(new).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
            }
            Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SkippedRow: View {
    let name: String
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).lineLimit(1).truncationMode(.middle)
            Text(reason).font(.caption).foregroundStyle(.red)
        }
        .accessibilityElement(children: .combine)
    }
}

extension RenameProposal {
    /// Why this row is left out of a rename.
    var reason: String {
        if case .error(let message) = status { return message }
        return ""
    }
}
