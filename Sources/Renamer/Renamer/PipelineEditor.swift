import SwiftUI
import RenameEngine

/// The rename steps, in order, and the editor for the selected one.
struct PipelineEditor: View {
    @Bindable var model: RenamerModel
    let settings: AppSettings
    let toasts: LGToastCenter
    @State private var selectedStep: UUID?

    private var selectedIndex: Int? {
        model.pipeline.steps.firstIndex { $0.id == selectedStep }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.pipeline.steps.isEmpty {
                LGStateView(.empty, title: "No steps yet",
                            message: "Add a step to build the new names. The preview updates as you type.")
                    .frame(maxHeight: .infinity)
            } else {
                stepList
            }
            Divider()
            ordering
            Divider()
            editor
        }
    }

    private var header: some View {
        HStack {
            Text("Steps").font(.headline)
            Spacer()
            PresetsMenu(model: model, toasts: toasts)
            Menu {
                ForEach(StepCatalog.groups) { group in
                    Section(group.title) {
                        ForEach(group.entries) { entry in
                            Button(entry.title) { add(entry.make(settings.numberPadding)) }
                        }
                    }
                }
            } label: {
                Label("Add Step", systemImage: "plus")
            }
            .fixedSize()
            .help("Add a rename step at the end")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var stepList: some View {
        List(selection: $selectedStep) {
            ForEach(Array($model.pipeline.steps.enumerated()), id: \.element.id) { index, $step in
                StepRow(step: $step, number: index + 1,
                        duplicate: { duplicate(step.id) }, delete: { delete(step.id) })
                    .tag(step.id)
            }
            .onMove { model.pipeline.steps.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { model.pipeline.steps.remove(atOffsets: $0) }
        }
        .listStyle(.inset)
        .frame(minHeight: 140)
        .onDeleteCommand { if let selectedStep { delete(selectedStep) } }
    }

    private var ordering: some View {
        VStack(alignment: .leading, spacing: 6) {
            sortOrder
            Picker("If names collide", selection: $model.pipeline.collisions) {
                ForEach(CollisionPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .fixedSize()
            .help("When two files would get the same name, or a name is already taken: show it as a problem, "
                  + "or add a number or letter before the extension. The preview shows every added part.")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var sortOrder: some View {
        HStack {
            Picker("Number in order of", selection: $model.pipeline.sort) {
                Text("Name (2 before 10)").tag(SortKey.naturalName)
                Text("Name (exact)").tag(SortKey.name)
                Text("Created").tag(SortKey.created)
                Text("Modified").tag(SortKey.modified)
                Text("Size").tag(SortKey.size)
                Text("Date taken (EXIF)").tag(SortKey.exifDate)
                Text("Order added").tag(SortKey.added)
            }
            Picker("Direction", selection: $model.pipeline.ascending) {
                Image(systemName: "arrow.up").tag(true).accessibilityLabel("Ascending")
                Image(systemName: "arrow.down").tag(false).accessibilityLabel("Descending")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Ascending or descending")
        }
        .help("The order used by numbering and {counter}")
    }

    @ViewBuilder private var editor: some View {
        if let index = selectedIndex {
            StepEditor(step: $model.pipeline.steps[index], newRandomValues: model.newRandomValues)
                .frame(minHeight: 220, maxHeight: .infinity)
        } else {
            Text(model.pipeline.steps.isEmpty ? "" : "Select a step to change it.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func add(_ kind: RenameStep.Kind) {
        let step = RenameStep(kind: kind)
        model.pipeline.steps.append(step)
        selectedStep = step.id
    }

    private func duplicate(_ id: UUID) {
        guard let index = model.pipeline.steps.firstIndex(where: { $0.id == id }) else { return }
        var copy = model.pipeline.steps[index]
        copy.id = UUID()
        model.pipeline.steps.insert(copy, at: index + 1)
        selectedStep = copy.id
    }

    private func delete(_ id: UUID) {
        model.pipeline.steps.removeAll { $0.id == id }
        if selectedStep == id { selectedStep = nil }
    }
}

private struct StepRow: View {
    @Binding var step: RenameStep
    let number: Int
    let duplicate: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Use step \(number)", isOn: $step.isEnabled)
                .labelsHidden()
                .help(step.isEnabled ? "Turn this step off" : "Turn this step on")
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(step.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(step.isEnabled ? .primary : .secondary)
            if step.target != .name {
                Text(step.target == .ext ? "extension" : "whole name")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }
            Spacer(minLength: 4)
            if let condition = step.condition {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
                    .help("Only for \(condition.summary)")
                    .accessibilityLabel("Has a condition: only for \(condition.summary)")
            }
            if let problem = stepProblem(step) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .help(problem)
                    .accessibilityLabel("Problem: \(problem)")
            }
            Button(action: duplicate) { Image(systemName: "plus.square.on.square") }
                .buttonStyle(.borderless)
                .help("Duplicate step \(number)")
                .accessibilityLabel("Duplicate step \(number)")
            Button(action: delete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Delete step \(number)")
                .accessibilityLabel("Delete step \(number)")
        }
        .contextMenu {
            Button("Duplicate", action: duplicate)
            Button("Delete", role: .destructive, action: delete)
        }
    }
}
