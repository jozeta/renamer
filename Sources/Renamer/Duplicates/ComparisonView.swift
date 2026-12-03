import SwiftUI
import AppKit
import FileCore
import DuplicateEngine

/// One group in detail: its files side by side, and for heuristic groups every pair with the
/// evidence behind its score.
struct ComparisonView: View {
    let group: DuplicateGroup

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
            Table(group.files) {
                TableColumn("Name") { item in
                    HStack(spacing: 8) {
                        Thumbnail(item: item)
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                    }
                    .help(item.url.path)
                }
                .width(min: 160, ideal: 240)
                TableColumn("Folder") { item in
                    Text(item.url.deletingLastPathComponent().path)
                        .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                }
                .width(min: 100, ideal: 160)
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
            .contextMenu(forSelectionType: FileItem.ID.self) { urls in
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
                    .disabled(urls.isEmpty)
            } primaryAction: { urls in
                NSWorkspace.shared.activateFileViewerSelecting(Array(urls))
            }
            .frame(minHeight: 140)
            if !group.pairs.isEmpty { pairs }
        }
        .padding(12)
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
