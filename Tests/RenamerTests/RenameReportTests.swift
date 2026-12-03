import XCTest
import History
@testable import Renamer

/// What the toast says after a rename or an undo.
final class RenameReportTests: XCTestCase {
    /// Review finding: an undo refused before anything moved used to show nothing at all.
    func testARefusedUndoSaysNothingMovedAndWhy() {
        let failure = JournalFailure(path: "/x/a.txt", message: "“a.txt” is gone or changed since the undo was planned.")
        let refused = RenameOutcome(journal: Journal(kind: .undo, entries: []), renamed: 0, failures: [failure])
        let message = RenameReport.message(for: refused, verb: "Moved back")
        XCTAssertEqual(message?.title, "Nothing was moved back")
        XCTAssertEqual(message?.type, .bad)
        XCTAssertEqual(message?.description, "“a.txt” is gone or changed since the undo was planned. Every item is where it was.")
    }

    func testADoneRenameCountsItsItems() {
        var journal = Journal(kind: .rename, entries: [])
        journal.state = .done
        let message = RenameReport.message(for: RenameOutcome(journal: journal, renamed: 2, failures: []), verb: "Renamed")
        XCTAssertEqual(message?.title, "Renamed 2 items")
        XCTAssertEqual(message?.type, .ok)
    }
}
