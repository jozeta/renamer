import SwiftUI
import FileCore

/// The bottom bar: what's listed, what's selected, a running scan, and any problems.
struct StatusBar: View {
    let model: FileListModel
    let selectionCount: Int
    @State private var showIssues = false

    var body: some View {
        HStack(spacing: 12) {
            Text(summary).monospacedDigit()
            if selectionCount > 0 {
                Text("\(selectionCount) selected").foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if case .scanning(let progress) = model.state {
                ProgressView().controlSize(.small)
                Text("Scanning: \(progress.filesFound) found")
                    .monospacedDigit()
                Text(progress.currentPath)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 260, alignment: .leading)
                Button("Cancel", action: model.cancel)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            if !model.issues.isEmpty {
                Button {
                    showIssues = true
                } label: {
                    Label("\(model.issues.count) could not be read", systemImage: "exclamationmark.triangle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(LadaGlass.Colors.warnText)
                .popover(isPresented: $showIssues, arrowEdge: .top) { IssueList(issues: model.issues) }
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: model.totalSize, countStyle: .file)
        let count = model.items.count
        return "\(count) \(count == 1 ? "item" : "items") · \(size)"
    }
}

private struct IssueList: View {
    let issues: [ScanIssue]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Items that could not be read").font(.headline)
            List(issues.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text(issues[index].url.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Text(issues[index].message).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 460, height: 240)
            Text("Check the folder's permissions, or give renamer access in System Settings → Privacy & Security.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding()
    }
}
