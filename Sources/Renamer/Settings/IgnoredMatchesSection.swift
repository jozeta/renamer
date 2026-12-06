import SwiftUI
import DuplicateEngine

/// Settings → Duplicates: the matches marked "not duplicates", newest first, to bring back.
struct IgnoredMatchesSection: View {
    let model: DuplicatesModel
    @State private var chosen = Set<IgnoredPair>()
    /// Rows shown at once; the list can hold 50,000 pairs.
    private static let shownLimit = 500

    private var pairs: [IgnoredPair] { Array(model.ignored.pairs.suffix(Self.shownLimit).reversed()) }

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
                List(pairs, id: \.self, selection: $chosen) { pair in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pair.first).lineLimit(1).truncationMode(.middle)
                        Text(pair.second).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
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

    private var footer: String {
        let count = model.ignored.pairs.count
        let shown = count > Self.shownLimit ? " The newest \(Self.shownLimit) are listed." : ""
        return "\(count) \(count == 1 ? "match" : "matches") hidden from results. A moved or renamed file is matched "
            + "again.\(shown)"
    }
}
