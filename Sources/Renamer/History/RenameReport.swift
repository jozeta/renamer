import Foundation
import History

struct ToastMessage: Equatable {
    let title: String
    let type: LGToastType
    var description: String?
    var duration: TimeInterval?
}

/// What the toast says after a rename or an undo.
enum RenameReport {
    /// `verb` is the past tense shown for a success: "Renamed", "Moved back".
    static func message(for outcome: RenameOutcome, verb: String) -> ToastMessage? {
        switch outcome.journal.state {
        case .done:
            let count = outcome.renamed == 1 ? "1 item" : "\(outcome.renamed) items"
            return ToastMessage(title: "\(verb) \(count)", type: .ok,
                                description: outcome.journal.kind == .rename ? "Undo with ⌥⌘Z or in History." : nil)
        case .rolledBack:
            return ToastMessage(title: "Nothing was renamed", type: .bad,
                                description: firstFailure(outcome) + "Every item is back at its old name.", duration: 8)
        case .failed:
            return ToastMessage(title: "Some items could not be put back", type: .bad,
                                description: "See History for where they are now.", duration: 0)
        case .running:
            // Refused before anything moved (an item changed since the plan): say so, and why.
            guard !outcome.failures.isEmpty else { return nil }
            return ToastMessage(title: "Nothing was \(verb.lowercased())", type: .bad,
                                description: firstFailure(outcome) + "Every item is where it was.", duration: 8)
        }
    }

    private static func firstFailure(_ outcome: RenameOutcome) -> String {
        outcome.failures.first.map { "\($0.message) " } ?? ""
    }
}
