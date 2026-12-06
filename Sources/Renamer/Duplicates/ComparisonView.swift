import SwiftUI
import AppKit
import FileCore
import DuplicateEngine

/// One group in detail: its files side by side, and for heuristic groups every pair with the
/// evidence behind its score.
struct ComparisonView: View {
    let group: DuplicateGroup
    @Bindable var model: DuplicatesModel
    /// Rows selected in the table (for Quick Look), not the files chosen for removal.
    @State private var selectedRows = Set<URL>()
    /// The files open in the compare sheet.
    @State private var comparing: [FileItem]?

    private var keeper: URL { model.keeper(of: group) }
    private var selectedHere: Int { group.files.filter { model.isSelected($0.url) }.count }

    /// Each file's name, with its folder when another file in the group has the same name.
    private var names: [URL: String] {
        let counts = Dictionary(group.files.map { ($0.name, 1) }, uniquingKeysWith: +)
        return Dictionary(group.files.map { item in
            (item.url, (counts[item.name] ?? 0) > 1 ? "\(item.parentName)/\(item.name)" : item.name)
        }) { first, _ in first }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            groupActions
            Table(group.files, selection: $selectedRows) {
                TableColumn("Remove") { item in
                    if let reason = model.lockReason(item.url) {
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.secondary)
                            .help(reason)
                            .accessibilityLabel("Locked: \(reason)")
                    } else {
                        Toggle("Remove \(item.name)", isOn: Binding(get: { model.isSelected(item.url) },
                                                                    set: { _ in model.toggle(item.url) }))
                            .labelsHidden()
                            .disabled(model.isRemoving)
                            .help(model.isSelected(item.url) ? "Will be removed" : "Will be kept")
                    }
                }
                .width(54)
                TableColumn("Name") { item in
                    HStack(spacing: 8) {
                        Thumbnail(item: item)
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        if item.url == keeper {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                                .help("Recommended to keep: \(model.rules.map(\.title).joined(separator: ", then "))")
                                .accessibilityLabel("Recommended to keep")
                        }
                    }
                    .help(item.url.path)
                }
                .width(min: 140, ideal: 200)
                TableColumn("Folder") { item in
                    Text(model.folderLabel(item.url))
                        .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 130)
                TableColumn("Size") { item in Text(DuplicateGroup.bytes(item.size)).monospacedDigit() }
                    .width(min: 60, ideal: 80)
                TableColumn("Modified") { item in
                    Text(item.modified.map { $0.formatted(date: .numeric, time: .shortened) } ?? "—").monospacedDigit()
                }
                .width(min: 90, ideal: 130)
                TableColumn("Status") { item in
                    if item.isCloudPlaceholder {
                        Text("In iCloud, not downloaded").foregroundStyle(.secondary)
                    }
                }
                .width(min: 60, ideal: 140)
            }
            .quickLook({ group.files.filter { selectedRows.contains($0.url) } }, selection: selectedRows)
            .contextMenu(forSelectionType: FileItem.ID.self) { urls in
                Button("Quick Look") { QuickLook.shared.toggle { group.files.filter { urls.contains($0.url) } } }
                    .disabled(urls.isEmpty)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
                    .disabled(urls.isEmpty)
                if urls.count == 1, let url = urls.first {
                    Button("Not a Duplicate of the Others") { model.dismiss(url, in: group) }
                        .disabled(model.isRemoving)
                }
            } primaryAction: { urls in
                NSWorkspace.shared.activateFileViewerSelecting(Array(urls))
            }
            .frame(minHeight: 140)
            if !group.pairs.isEmpty { pairs }
        }
        .padding(12)
        .sheet(isPresented: Binding(get: { comparing != nil }, set: { if !$0 { comparing = nil } })) {
            if let comparing {
                CompareSheet(group: group, files: comparing, model: model) { self.comparing = nil }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                LGChip(group.chip.0, status: group.chip.1)
                Text(group.kind.title).font(.title3.bold())
            }
            Text(summary).foregroundStyle(.secondary)
            if let hash = group.hash {
                Text("Hash \(hash)").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
    }

    /// Selection for this group alone.
    private var groupActions: some View {
        HStack(spacing: 8) {
            Text("\(selectedHere) of \(group.files.count) chosen to remove").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button(group.kind == .identical ? "Apply Rules" : "Apply Rules to This Group") { model.applyRules(to: group) }
                .help(group.kind == .identical
                      ? "Choose every file but the one the rules keep"
                      : "These files aren't identical. Choose every file but the one the rules keep, in this group only.")
            Button("Invert") { model.invert(group) }
                .help("Swap chosen and kept files. At least one file stays.")
            Button("Compare…") { comparing = CompareDetails.files(for: group, selected: selectedRows, keeper: keeper) }
                .help("Show the files side by side, with one zoom for all. Select 2–4 rows to choose which.")
            Button("Not Duplicates") { model.dismiss(group) }
                .help("Hide this group, now and in later searches. Settings → Duplicates lists what you hid.")
        }
        .disabled(model.isRemoving)
    }

    private var summary: String {
        var parts = ["\(group.files.count) files", DuplicateGroup.bytes(group.totalSize)]
        if let saving = group.shownSaving { parts.append("up to \(DuplicateGroup.bytes(saving)) can be freed") }
        switch group.kind {
        case .identical: parts.append("only identical content scores 100")
        case .likelyRelated, .visuallySimilar:
            parts.append("score of the least similar pair; not a probability")
        case .emptyFiles: break
        }
        return parts.joined(separator: " · ")
    }

    private var pairs: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why they are grouped").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(group.pairs.enumerated()), id: \.offset) { _, pair in
                        PairEvidence(pair: pair, first: names[pair.first] ?? "", second: names[pair.second] ?? "")
                    }
                }
            }
            .frame(maxHeight: 220)
        }
    }
}

private struct PairEvidence: View {
    let pair: PairScore
    let first: String
    let second: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(first)  ↔  \(second)").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("Score \(pair.score)").monospacedDigit().foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
                ForEach(Array(pair.evidence.enumerated()), id: \.offset) { _, evidence in
                    GridRow {
                        Text(evidence.criterion).foregroundStyle(.secondary)
                        Text(evidence.observed).lineLimit(2)
                        Text("+\(evidence.contribution)").monospacedDigit().foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                    }
                    .font(.callout)
                }
            }
            if pair.evidence.reduce(0, { $0 + $1.contribution }) > pair.score {
                Text("Capped at 99: only identical content scores 100.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }
}
