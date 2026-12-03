import XCTest
import History
@testable import Renamer

/// Review findings: History counts what an operation actually did, not what was planned.
final class HistoryLabelsTests: XCTestCase {
    private func trash(planned: Int, trashed: Int, restored: Int = 0) -> Journal {
        let entries = (0..<planned).map { index in
            var entry = RemovalEntry(original: "/x/\(index).txt", size: 1, identity: nil,
                                     trashed: index < trashed ? "/T/\(index).txt" : nil)
            entry.restored = index < restored
            return entry
        }
        return Journal(kind: .trash, removals: entries)
    }

    func testATitleCountsTheFilesThatWent() {
        XCTAssertEqual(trash(planned: 3, trashed: 3).title, "Moved 3 files to the Trash")
        XCTAssertEqual(trash(planned: 3, trashed: 2).title, "Moved 2 of 3 files to the Trash")
        XCTAssertEqual(trash(planned: 2, trashed: 0).title, "Moved 0 of 2 files to the Trash")
        XCTAssertEqual(trash(planned: 1, trashed: 1).title, "Moved 1 file to the Trash")
    }

    func testARestoreLabelSaysHowMuchCameBack() {
        XCTAssertNil(trash(planned: 2, trashed: 2).restoreLabel)
        XCTAssertEqual(trash(planned: 2, trashed: 2, restored: 1).restoreLabel, "Partly restored")
        XCTAssertEqual(trash(planned: 2, trashed: 2, restored: 2).restoreLabel, "Restored")
        // Files that never reached the Trash don't count against "Restored".
        XCTAssertEqual(trash(planned: 3, trashed: 2, restored: 2).restoreLabel, "Restored")
    }
}
