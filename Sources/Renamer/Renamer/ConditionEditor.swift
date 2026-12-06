import SwiftUI
import FileCore
import RenameEngine

/// "Only for files that…": limits a step to some files. Off means every file.
struct ConditionEditor: View {
    @Binding var condition: StepCondition?

    private var isOn: Binding<Bool> {
        Binding(get: { condition != nil },
                set: { condition = $0 ? StepCondition(match: .all, criteria: [Criterion(test: .kind(.image))]) : nil })
    }

    var body: some View {
        Section {
            Toggle("Only for some files", isOn: isOn)
                .help("Limit this step to files of a kind, with an extension, a name or a size. "
                      + "Checked against each file's name before any step changes it.")
            if let current = condition {
                Picker("Files that match", selection: Binding(get: { current.match }, set: { condition?.match = $0 })) {
                    Text("all of these").tag(StepCondition.Match.all)
                    Text("any of these").tag(StepCondition.Match.any)
                }
                ForEach(current.criteria.indices, id: \.self) { index in
                    CriterionRow(criterion: Binding(get: { condition?.criteria[safe: index] ?? current.criteria[index] },
                                                    set: { if condition?.criteria.indices.contains(index) == true {
                                                        condition?.criteria[index] = $0
                                                    } }),
                                 remove: { condition?.criteria.remove(at: index) })
                }
                Button("Add Criterion", systemImage: "plus") {
                    condition?.criteria.append(Criterion(test: .extensions(["jpg"])))
                }
                .disabled(current.criteria.count >= StepCondition.maxCriteria)
                .help("At most \(StepCondition.maxCriteria) criteria")
                if current.criteria.isEmpty {
                    Text("With no criteria the step applies to every file.").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Applies to")
        }
    }
}

private struct CriterionRow: View {
    @Binding var criterion: Criterion
    let remove: () -> Void

    private enum Choice: String, CaseIterable, Identifiable {
        case kind, extensions, contains, matches, size, folder
        var id: String { rawValue }
        var title: String {
            switch self {
            case .kind: "Kind is"
            case .extensions: "Extension is"
            case .contains: "Name contains"
            case .matches: "Name matches regex"
            case .size: "Size is"
            case .folder: "Is a folder"
            }
        }
    }

    private var choice: Binding<Choice> {
        Binding(get: {
            switch criterion.test {
            case .kind: .kind
            case .extensions: .extensions
            case .nameContains: .contains
            case .nameMatches: .matches
            case .size: .size
            case .isFolder: .folder
            }
        }, set: { choice in
            criterion.test = switch choice {
            case .kind: .kind(.image)
            case .extensions: .extensions([])
            case .contains: .nameContains("")
            case .matches: .nameMatches("")
            case .size: .size(min: nil, max: nil)
            case .folder: .isFolder
            }
        })
    }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Not", isOn: $criterion.negated)
                .help("Match files where this is not true")
            Picker("Criterion", selection: choice) {
                ForEach(Choice.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            value
            Button(action: remove) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Remove this criterion")
                .accessibilityLabel("Remove criterion")
        }
    }

    @ViewBuilder private var value: some View {
        switch criterion.test {
        case let .kind(kind):
            Picker("Kind", selection: Binding(get: { kind }, set: { criterion.test = .kind($0) })) {
                ForEach(FileKind.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
        case let .extensions(list):
            TextField("Extensions", text: Binding(get: { list.joined(separator: ", ") }, set: { text in
                criterion.test = .extensions(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            }), prompt: Text("jpg, png"))
            .labelsHidden()
        case let .nameContains(text):
            TextField("Text", text: Binding(get: { text }, set: { criterion.test = .nameContains($0) }), prompt: Text("text"))
                .labelsHidden()
        case let .nameMatches(pattern):
            TextField("Pattern", text: Binding(get: { pattern }, set: { criterion.test = .nameMatches($0) }),
                      prompt: Text("^IMG_\\d+"))
                .labelsHidden()
        case let .size(min, max):
            megabytes("At least", min) { criterion.test = .size(min: $0, max: max) }
            megabytes("At most", max) { criterion.test = .size(min: min, max: $0) }
        case .isFolder:
            Spacer()
        }
    }

    /// A size field in MB; empty is open-ended.
    private func megabytes(_ label: String, _ bytes: Int64?, set: @escaping (Int64?) -> Void) -> some View {
        TextField(label, value: Binding(get: { bytes.map { Double($0) / 1_000_000 } },
                                        set: { set($0.flatMap { Criterion.bytes(megabytes: $0) }) }),
                  format: .number, prompt: Text("\(label.lowercased()) MB"))
            .help("\(label), in megabytes. Leave empty for no limit.")
            .accessibilityLabel("\(label), megabytes")
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
