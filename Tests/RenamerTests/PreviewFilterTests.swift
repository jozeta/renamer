import XCTest
import FileCore
import RenameEngine
@testable import Renamer

final class PreviewFilterTests: XCTestCase {
    private var item: FileItem!

    override func setUpWithError() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-filter-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        item = try FileItem.load(url)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: item.url)
    }

    private func proposal(_ status: RenameStatus, warnings: [String] = []) -> RenameProposal {
        RenameProposal(item: item, newName: "x.txt", status: status, warnings: warnings)
    }

    func testChangedShowsOnlyRowsThatWillBeRenamed() {
        XCTAssertTrue(PreviewFilter.changed.includes(proposal(.ok)))
        XCTAssertFalse(PreviewFilter.changed.includes(proposal(.unchanged)))
        XCTAssertFalse(PreviewFilter.changed.includes(proposal(.error("no"))))
    }

    func testProblemsShowsErrorsAndWarnings() {
        XCTAssertTrue(PreviewFilter.problems.includes(proposal(.error("no"))))
        XCTAssertTrue(PreviewFilter.problems.includes(proposal(.ok, warnings: ["hidden"])))
        XCTAssertFalse(PreviewFilter.problems.includes(proposal(.ok)))
    }

    func testRowsWithoutAPreviewYetShowOnlyUnderAll() {
        XCTAssertTrue(PreviewFilter.all.includes(nil))
        XCTAssertFalse(PreviewFilter.changed.includes(nil))
        XCTAssertFalse(PreviewFilter.problems.includes(nil))
    }
}
