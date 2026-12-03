import SwiftUI
import DuplicateEngine

extension DuplicateGroup {
    /// The score chip: "100 Identical", "92 Very high" …. A score, never a probability.
    var chip: (String, LGChip.Status) {
        switch kind {
        case .identical: ("100 Identical", .ok)
        case .emptyFiles: ("Empty files", .neutral)
        case .likelyRelated, .visuallySimilar:
            ("\(score) \(ScoreCategory(score).title)", score >= 90 ? .warn : .neutral)
        }
    }

    /// One line on why these files are grouped, from the evidence.
    var explanation: String {
        let reasons = evidence.map(\.observed).joined(separator: ", ")
        return reasons.isEmpty ? kind.title : "\(kind.title): \(reasons)"
    }

    static func bytes(_ size: Int64) -> String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

    /// Space freed by keeping one copy, for groups of copies only. Likely-related files are not
    /// copies, so no saving is claimed for them.
    var shownSaving: Int64? {
        kind == .identical && potentialSaving > 0 ? potentialSaving : nil
    }
}

/// A group in the results list.
struct DuplicateGroupRow: View {
    let group: DuplicateGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                LGChip(group.chip.0, status: group.chip.1)
                Text(group.files.first?.name ?? "").fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text("\(group.files.count) files").foregroundStyle(.secondary).monospacedDigit()
            }
            Text(group.explanation).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 10) {
                Text(DuplicateGroup.bytes(group.totalSize))
                if let saving = group.shownSaving {
                    Text("up to \(DuplicateGroup.bytes(saving)) saved")
                }
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
