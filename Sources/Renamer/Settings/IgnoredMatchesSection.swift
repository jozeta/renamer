import SwiftUI
import DuplicateEngine

/// Settings → Duplicates: the matches marked "not duplicates", newest first, to bring back.
struct IgnoredMatchesSection: View {
    let model: DuplicatesModel
    @State private var chosen = Set<IgnoredMatch>()
    /// Rows shown at once; the list can hold many decisions.
    private static let shownLimit = 500

    private var entries: [IgnoredMatch] { Array(model.ignored.entries.suffix(Self.shownLimit).reversed()) }

    var body: some View {
        LGSettingsSection("Not duplicates", footer: footer) {
            if let warning = model.ignoredWarning {
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if model.ignored.isEmpty {
                Text("No matches are hidden. In the results, use Not Duplicates on a group, or "
                     + "“Not a Duplicate of the Others” on a file.")
                    .foregroundStyle(.secondary)
            } else {
                List(entries, selection: $chosen) { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.title(entry)).lineLimit(1).truncationMode(.middle)
                        Text(Self.detail(entry)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    .help(([entry.file].compactMap { $0 } + entry.paths.prefix(20)).joined(separator: "\n"))
                    .accessibilityElement(children: .combine)
                }
                .frame(minHeight: 120, maxHeight: 200)
                HStack {
                    Button("Show Again") {
                        model.forgetIgnored(chosen)
                        chosen = []
                    }
                    .disabled(chosen.isEmpty)
                    .help("These matches show again in results")
                    Spacer()
                    Button("Show All Again") {
                        model.forgetAllIgnored()
                        chosen = []
                    }
                }
            }
        }
    }

    private static func title(_ entry: IgnoredMatch) -> String {
        entry.file ?? "\(entry.paths.count) files: \(entry.paths.first ?? "")"
    }

    private static func detail(_ entry: IgnoredMatch) -> String {
        let others = entry.paths.count
        if entry.file != nil { return "not a duplicate of \(others) \(others == 1 ? "file" : "files"), e.g. \(entry.paths.first ?? "")" }
        return "not duplicates of each other"
    }

    private var footer: String {
        let count = model.ignored.entries.count
        let shown = count > Self.shownLimit ? " The newest \(Self.shownLimit) are listed." : ""
        return "\(count) \(count == 1 ? "decision" : "decisions") hiding matches from results. A moved or renamed file is matched "
            + "again.\(shown)"
    }
}
