import XCTest
import History
@testable import Renamer

/// Review finding: the Undo button explains itself correctly in every state.
final class UndoHelpTests: XCTestCase {
    private func help(_ state: Journal.State, undone: Bool = false, canUndo: Bool = false, interrupted: Bool = false) -> String {
        UndoHelp.text(state: state, undone: undone, canUndo: canUndo, interrupted: interrupted)
    }

    func testARunningOperationSaysItIsStillRunning() {
        XCTAssertTrue(help(.running).contains("still running"))
    }

    /// Review finding: one cut off in an earlier session will never finish by itself.
    func testAnInterruptedOperationPointsToTheRecoveryBanner() {
        let text = help(.running, interrupted: true)
        XCTAssertFalse(text.contains("still running"))
        XCTAssertTrue(text.contains("banner"))
    }

    func testARolledBackOperationSaysNothingChanged() {
        XCTAssertTrue(help(.rolledBack).contains("put back"))
    }

    func testTheOtherStates() {
        XCTAssertTrue(help(.done, undone: true).contains("already been undone"))
        XCTAssertTrue(help(.done).contains("nothing to undo"))
        XCTAssertTrue(help(.failed, canUndo: true).contains("left at their new names"))
        XCTAssertTrue(help(.done, canUndo: true).contains("before anything moves"))
    }
}
