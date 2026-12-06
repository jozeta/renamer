import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FileCore
import DuplicateEngine
import History

/// The Duplicates section: choose what to scan, follow the scan, read the groups.
struct DuplicatesView: View {
    @Bindable var model: DuplicatesModel
    let settings: AppSettings
    let renamerCount: Int
    let toasts: LGToastCenter
    @State private var removal: RemovalRequest?

    var body: some View {
        Group {
            switch model.phase {
            case .idle: setup
            case .collecting(let found):
                progress(title: "Collecting files", detail: "\(found) found")
            case .scanning(let stage, let hashing):
                progress(title: stage.title, detail: hashing.map(Self.describe) ?? "", fraction: hashing.map(Self.fraction))
            case .finished(let result): results(result)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Duplicates")
        .toolbar { toolbar }
        .sheet(item: $removal) { request in
            RemovalConfirmation(request: request, confirm: { confirm(request) }, cancel: { removal = nil })
        }
        .focusedSceneValue(\.canRemoveDuplicates, model.result != nil && !model.selected.isEmpty && !model.isRemoving)
        .onReceive(NotificationCenter.default.publisher(for: .trashDuplicatesCommand)) { _ in requestRemoval(permanently: false) }
        .onReceive(NotificationCenter.default.publisher(for: .deleteDuplicatesCommand)) { _ in requestRemoval(permanently: true) }
    }

    // MARK: Removing

    private func requestRemoval(permanently: Bool) {
        guard model.result != nil, !model.selected.isEmpty, !model.isRemoving else { return }
        removal = RemovalRequest(plan: model.removalPlan(), permanently: permanently)
    }

    private func confirm(_ request: RemovalRequest) {
        removal = nil
        Task {
            let outcome = await model.remove(request.plan, permanently: request.permanently)
            report(outcome, permanently: request.permanently)
        }
    }

    private func report(_ outcome: RemovalOutcome, permanently: Bool) {
        let files = outcome.done == 1 ? "1 file" : "\(outcome.done) files"
        if outcome.failures.isEmpty {
            toasts.show(permanently ? "Deleted \(files) permanently" : "Moved \(files) to the Trash",
                        type: outcome.historyWarning == nil ? .ok : .bad,
                        description: outcome.historyWarning ?? (permanently ? nil : "Put them back from History if you need to."),
                        duration: outcome.historyWarning == nil ? nil : 0)
        } else {
            let failed = outcome.failures.count == 1 ? "1 file was left as it is" : "\(outcome.failures.count) files were left as they are"
            toasts.show(failed, type: .bad,
                        description: (outcome.failures.first.map { "\($0.message) " } ?? "")
                            + "History lists each file. \(outcome.done == 0 ? "Nothing" : files) removed."
                            + (outcome.historyWarning.map { " \($0)" } ?? ""),
                        duration: 0)
        }
    }

    // MARK: Setup

    private var setup: some View {
        Form {
            Section {
                Picker("Look in", selection: $model.source) {
                    ForEach(DuplicatesModel.Source.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if model.source == .folders {
                Section {
                    if model.folders.isEmpty {
                        Text("Add the folders or drives to search. Drop them here, or choose Add Folders….")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.folders, id: \.self) { folder in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(folder.path).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button {
                                model.folders.removeAll { $0 == folder }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove this folder from the search")
                            .accessibilityLabel("Remove \(folder.lastPathComponent)")
                        }
                    }
                    Button("Add Folders…", action: chooseFolders)
                } header: {
                    Text("Folders")
                } footer: {
                    Text(scanningNote).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text(renamerCount == 1 ? "1 file in the Renamer list." : "\(renamerCount) files in the Renamer list.")
                        .foregroundStyle(.secondary)
                }
            }
            SearchTypesSection(kinds: Binding(get: { settings.duplicateOptions.kinds },
                                              set: { settings.duplicateOptions.kinds = $0 }),
                               extensions: Binding(get: { settings.duplicateOptions.extensions },
                                                   set: { settings.duplicateOptions.extensions = $0 }))
            Section {
                let options = settings.duplicateOptions
                LabeledContent("Content", value: options.findExact ? options.algorithm.title : "Not compared")
                LabeledContent("Similar images", value: options.findSimilarImages
                    ? "\(options.imageAlgorithm.title), up to \(options.scoring.imageDistance) of 64 bits apart, "
                        + "from score \(model.minimumScore)"
                    : "Not compared")
                LabeledContent("Likely related",
                               value: options.findSimilarNames ? "Shown from score \(model.minimumScore)" : "Not compared")
                LabeledContent("Smallest file", value: DuplicateGroup.bytes(options.minimumSize))
            } header: {
                Text("Comparing")
            } footer: {
                Text("Change these in Settings → Duplicates. Nothing is moved or deleted by a scan.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Find Duplicates", action: model.start)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!model.canStart)
                    .help(model.canStart ? "Start comparing" : "Add a folder (or files to the Renamer list) first")
            }
        }
        .formStyle(.grouped)
        .dropDestination(for: URL.self) { urls, _ in
            let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            model.addFolders(folders)
            return !folders.isEmpty
        }
    }

    private var scanningNote: String {
        let options = settings.scanOptions
        let subfolders = options.recursive ? "included" : "not included"
        let hidden = options.includeHidden ? "included" : "left out"
        return "Subfolders \(subfolders), hidden files \(hidden), as set in Settings → Scanning. "
            + "Files in iCloud that aren't downloaded are compared by name only, never downloaded."
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        if panel.runModal() == .OK { model.addFolders(panel.urls) }
    }

    // MARK: Progress

    private func progress(title: String, detail: String, fraction: Double? = nil) -> some View {
        VStack(spacing: 14) {
            LGStateView(.loading, title: title, message: detail.isEmpty ? nil : detail)
                .frame(maxHeight: 220)
            if let fraction {
                ProgressView(value: fraction).frame(width: 320)
                    .accessibilityLabel("Progress")
            }
            Button("Cancel", action: model.cancel)
                .keyboardShortcut(.cancelAction)
        }
        .padding()
    }

    private static func describe(_ progress: HashProgress) -> String {
        let step = switch progress.stage {
        case .partial: "Quick check"
        case .full: "Full check"
        case .images: "Images"
        }
        return "\(step): \(progress.done) of \(progress.total) files · \(DuplicateGroup.bytes(progress.bytes)) read"
    }

    private static func fraction(_ progress: HashProgress) -> Double {
        progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total)
    }

    // MARK: Results

    @ViewBuilder
    private func results(_ result: DuplicateResult) -> some View {
        if result.groups.isEmpty {
            LGStateView(.success, title: "No duplicates found",
                        message: "\(result.filesCompared) files compared.", actionTitle: "New Search", action: model.clearResult)
        } else {
            VStack(spacing: 0) {
                summaryBar(result)
                Divider()
                FillingSplitView {
                    List(model.visibleGroups, selection: $model.selectedGroupID) { group in
                        DuplicateGroupRow(group: group).tag(group.id)
                    }
                    .overlay {
                        if model.visibleGroups.isEmpty {
                            LGStateView(.empty, title: "No groups to show", message: "Change the filter or the minimum score.")
                        }
                    }
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 720, maxHeight: .infinity)
                    detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                SelectionBar(model: model, requestRemoval: requestRemoval)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let group = model.selectedGroup {
            ComparisonView(group: group, model: model)
        } else {
            LGStateView(.empty, title: "Select a group", message: "Its files, and why they are grouped, are shown here.")
        }
    }

    private func summaryBar(_ result: DuplicateResult) -> some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $model.filter) {
                ForEach(DuplicatesModel.GroupFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            KindFilterMenu(kinds: $model.kindFilter)
            Stepper("From score \(model.minimumScore)", value: $model.minimumScore, in: 50...99)
                .monospacedDigit()
                .fixedSize()
                .help("Likely-related and visually similar groups scoring lower are hidden. Identical groups always show.")
            Spacer(minLength: 8)
            Text(summary(result)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            let hasNotes = !result.issues.isEmpty || !result.warnings.isEmpty || result.skippedPlaceholders > 0
            if hasNotes || !model.collectIssues.isEmpty {
                NotesButton(result: result, collectIssues: model.collectIssues)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func summary(_ result: DuplicateResult) -> String {
        let groups = model.visibleGroups.count
        return "\(groups) \(groups == 1 ? "group" : "groups") · \(result.filesCompared) files compared · "
            + (result.potentialSaving > 0 ? "up to \(DuplicateGroup.bytes(result.potentialSaving)) in identical copies"
                : "no identical copies")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if model.result != nil, !model.visibleGroups.isEmpty {
                ExportReportMenu(model: model, toasts: toasts)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            if model.result != nil {
                Button { model.clearResult() } label: {
                    Label("New Search", systemImage: "arrow.counterclockwise")
                }
                .help("Back to choosing what to search")
            }
        }
    }

}

/// Unreadable files, skipped cloud files and comparison limits, behind one button.
private struct NotesButton: View {
    let result: DuplicateResult
    let collectIssues: [ScanIssue]
    @State private var shown = false

    private var issues: [ScanIssue] { collectIssues + result.issues }

    var body: some View {
        Button { shown = true } label: {
            Label("Notes", systemImage: "exclamationmark.triangle")
        }
        .help("Files that couldn't be compared, and other notes")
        .popover(isPresented: $shown) {
            VStack(alignment: .leading, spacing: 8) {
                if result.skippedPlaceholders > 0 {
                    Text("\(result.skippedPlaceholders) files in iCloud or another cloud folder aren't on this Mac; "
                         + "they were compared by name only.")
                }
                ForEach(result.warnings, id: \.self) { Text($0) }
                if !issues.isEmpty {
                    Text("\(issues.count) couldn't be read:").font(.headline)
                    List(issues, id: \.url) { issue in
                        VStack(alignment: .leading) {
                            Text(issue.url.path).lineLimit(1).truncationMode(.middle)
                            Text(issue.message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 180)
                }
            }
            .padding(12)
            .frame(width: 440)
        }
    }
}

/// Saves the groups shown as a CSV or JSON report.
private struct ExportReportMenu: View {
    let model: DuplicatesModel
    let toasts: LGToastCenter

    var body: some View {
        Menu {
            ForEach(DuplicatesModel.ReportFormat.allCases) { format in
                Button(format.title) { export(format) }
            }
        } label: {
            // With the title shown: as an icon alone, VoiceOver reads it as "Share" whatever its label says.
            Label("Export Report", systemImage: "square.and.arrow.up")
                .labelStyle(.titleAndIcon)
        }
        .help("Save the groups shown, with scores, explanations and what is chosen, as a file")
    }

    private func export(_ format: DuplicatesModel.ReportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .csv ? .commaSeparatedText : .json]
        panel.nameFieldStringValue = "Duplicates report.\(format.rawValue)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let groups = model.visibleGroups.count
        Task {
            do throws(UserFileError) {
                try await model.exportReport(format, to: url)
                toasts.show("Saved the report", type: .ok, description: groups == 1 ? "1 group" : "\(groups) groups")
            } catch {
                toasts.show("The report couldn’t be saved", type: .bad, description: error.message, duration: 8)
            }
        }
    }
}
