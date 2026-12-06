import SwiftUI
import FileCore
import DuplicateEngine
import History

/// A removal as shown to the user for confirmation.
struct RemovalRequest: Identifiable {
    let plan: RemovalPlan
    let permanently: Bool
    let id = UUID()
}

/// The summary before anything is removed: every file with its full path, what can't be removed and
/// why, the files that aren't proven copies, and the space it frees. Deleting permanently needs a
/// second, explicit confirmation; so does removing every file of a group.
struct RemovalConfirmation: View {
    let request: RemovalRequest
    /// The files of the plan on drives without a Trash.
    let withoutTrash: ([FileItem]) async -> [FileItem]
    let confirm: () -> Void
    let cancel: () -> Void
    @State private var noTrash: [FileItem] = []
    @State private var understood = false
    @State private var wholeGroupsAccepted = false

    private var plan: RemovalPlan { request.plan }
    private var notIdentical: Set<URL> { Set(plan.chosenNotIdentical.map(\.url)) }
    private var copies: [FileItem] { plan.items.filter { !notIdentical.contains($0.url) } }
    private var canConfirm: Bool {
        !plan.isEmpty && (plan.wholeGroups.isEmpty || wholeGroupsAccepted) && (!request.permanently || understood)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            Text(explanation).foregroundStyle(.secondary)
            if !noTrash.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This drive has no Trash. These files can only be deleted permanently and can't be "
                             + "restored from History.")
                        Text(noTrash.prefix(3).map(\.name).joined(separator: ", ")
                             + (noTrash.count > 3 ? " and \(noTrash.count - 3) more" : ""))
                            .foregroundStyle(.secondary)
                        if !request.permanently {
                            Text("Move to Trash will skip them and list them as not removed.").foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .padding(10)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            List {
                if !copies.isEmpty {
                    Section(request.permanently ? "Deleted (\(copies.count))" : "To the Trash (\(copies.count))") {
                        ForEach(copies) { RemovalRow(item: $0) }
                    }
                }
                if !plan.chosenNotIdentical.isEmpty {
                    Section("Not identical, chosen by you (\(plan.chosenNotIdentical.count))") {
                        ForEach(plan.chosenNotIdentical) { RemovalRow(item: $0) }
                    }
                }
                if !plan.blocked.isEmpty {
                    Section("Can't be removed (\(plan.blocked.count))") {
                        ForEach(plan.blocked) { blocked in SkippedRow(name: blocked.item.url.path, reason: blocked.reason) }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 240)
            if !plan.wholeGroups.isEmpty {
                Toggle(isOn: $wholeGroupsAccepted) {
                    Text(plan.wholeGroups.count == 1
                         ? "Every file of 1 group is chosen, so none of it is kept. Remove them all anyway."
                         : "Every file of \(plan.wholeGroups.count) groups is chosen, so none of them is kept. "
                            + "Remove them all anyway.")
                }
            }
            if request.permanently {
                Toggle("I understand these files can't be restored, from the Trash or from History.", isOn: $understood)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                if request.permanently {
                    Button("Delete Permanently", role: .destructive, action: confirm)
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(!canConfirm)
                } else {
                    Button("Move to Trash", action: confirm)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canConfirm)
                }
            }
        }
        .padding(20)
        .task { noTrash = await withoutTrash(plan.items) }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 460, idealHeight: 560)
    }

    private var title: String {
        let count = plan.items.count == 1 ? "1 file" : "\(plan.items.count) files"
        return request.permanently ? "Delete \(count) permanently?" : "Move \(count) to the Trash?"
    }

    private var explanation: String {
        let freed = "Up to \(DuplicateGroup.bytes(plan.size)) freed (less where APFS copies share storage)."
        return request.permanently
            ? "\(freed) The files are not moved to the Trash: they are gone for good."
            : "\(freed) You can put them back from History while they are in the Trash."
    }
}

private struct RemovalRow: View {
    let item: FileItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(DuplicateGroup.bytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(item.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.head)
        }
        .help(item.url.path)
        .accessibilityElement(children: .combine)
    }
}

/// Restoring files of a trash operation: what goes back, and what can't and why.
struct RestoreConfirmation: View {
    let request: RestoreRequest
    let restore: () -> Void
    let cancel: () -> Void

    private var possible: [RestoreItem] { request.items.filter { $0.problem == nil } }
    private var blocked: [RestoreItem] { request.items.filter { $0.problem != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(possible.count == 1 ? "Put 1 file back?" : "Put \(possible.count) files back?").font(.title2.bold())
            Text("Files go back from the Trash to where they were. A file whose name has been taken since stays in the Trash.")
                .foregroundStyle(.secondary)
            List {
                Section("Back to its folder (\(possible.count))") {
                    ForEach(possible, id: \.index) { item in
                        ChangeRow(old: "Trash", new: name(item.original), folder: folder(item.original))
                    }
                }
                if !blocked.isEmpty {
                    Section("Can't go back (\(blocked.count))") {
                        ForEach(blocked, id: \.index) { item in SkippedRow(name: item.original, reason: item.problem ?? "") }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 240)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Restore", action: restore)
                    .keyboardShortcut(.defaultAction)
                    .disabled(possible.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 680, minHeight: 440, idealHeight: 520)
    }

    private func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    private func folder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
}
