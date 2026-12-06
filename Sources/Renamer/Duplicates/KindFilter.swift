import SwiftUI
import FileCore

/// Names a set of kinds: "All kinds" when empty.
func kindsTitle(_ kinds: Set<FileKind>) -> String {
    guard !kinds.isEmpty else { return "All kinds" }
    return FileKind.allCases.filter(kinds.contains).map(\.label).joined(separator: ", ")
}

/// Chooses kinds of file as a row of toggle buttons; none chosen means all.
struct KindToggles: View {
    @Binding var kinds: Set<FileKind>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(FileKind.allCases) { kind in
                Toggle(kind.label, isOn: Binding(get: { kinds.contains(kind) },
                                                 set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } }))
                    .toggleStyle(.button)
                    .accessibilityLabel("Search \(kind.label.lowercased()) files")
            }
        }
    }
}

/// The search setup's file-type section: kinds and extra extensions.
struct SearchTypesSection: View {
    @Binding var kinds: Set<FileKind>
    @Binding var extensions: [String]
    @State private var typed = ""

    var body: some View {
        Section {
            KindToggles(kinds: $kinds)
            TextField("Also these extensions", text: $typed, prompt: Text("e.g. jpg, png, psd"))
                .onAppear { typed = extensions.joined(separator: ", ") }
                .onChange(of: typed) { extensions = typed.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init) }
        } header: {
            Text("File types")
        } footer: {
            Text(kinds.isEmpty && extensions.isEmpty
                 ? "Every kind of file is searched. Choose kinds or extensions to search only those (faster)."
                 : "Only \(searchedDescription) are searched.")
                .foregroundStyle(.secondary)
        }
    }

    private var searchedDescription: String {
        let parts = FileKind.allCases.filter(kinds.contains).map { $0.label.lowercased() }
            + extensions.map { ".\($0)" }
        return parts.joined(separator: ", ") + " files"
    }
}

/// The results bar's kind filter: shows groups with a file of the chosen kinds, without a new search.
struct KindFilterMenu: View {
    @Binding var kinds: Set<FileKind>

    var body: some View {
        Menu {
            ForEach(FileKind.allCases) { kind in
                Toggle(kind.label, isOn: Binding(get: { kinds.contains(kind) },
                                                 set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } }))
            }
            Divider()
            Button("All Kinds") { kinds = [] }
                .disabled(kinds.isEmpty)
        } label: {
            Label(kindsTitle(kinds), systemImage: "line.3.horizontal.decrease.circle")
                .labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .help("Show only groups with a file of these kinds")
        .accessibilityLabel("File kinds: \(kindsTitle(kinds))")
    }
}
