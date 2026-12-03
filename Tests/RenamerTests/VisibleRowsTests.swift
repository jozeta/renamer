import XCTest
@testable import FileCore
import RenameEngine
@testable import Renamer

/// The rows the file table shows: filtered and sorted off the main thread, newest request wins.
@MainActor
final class VisibleRowsTests: XCTestCase {
    private func item(_ name: String, size: Int64 = 1) -> FileItem {
        let url = URL(fileURLWithPath: "/test/" + name)
        return FileItem(url: url, name: name, parentName: "test", isDirectory: false, isPackage: false, isSymlink: false,
                        isHidden: false, size: size, created: nil, modified: nil, accessed: nil, contentType: nil,
                        fileID: nil, volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    private let byName = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)]

    func testRowsAreSortedNaturally() async {
        let rows = VisibleRows()
        rows.update(items: [item("file 10"), item("file 2"), item("file 1")], proposals: [:], filter: .all, sort: byName)
        await rows.waitUntilCurrent()
        XCTAssertEqual(rows.items.map(\.name), ["file 1", "file 2", "file 10"])
    }

    func testTheFilterUsesThePreview() async {
        let changing = item("a"), staying = item("b")
        let proposals = [changing.id: RenameProposal(item: changing, newName: "c", status: .ok),
                         staying.id: RenameProposal(item: staying, newName: "b", status: .unchanged)]
        let rows = VisibleRows()
        rows.update(items: [staying, changing], proposals: proposals, filter: .changed, sort: byName)
        await rows.waitUntilCurrent()
        XCTAssertEqual(rows.items.map(\.name), ["a"])
    }

    func testTheNewestRequestWins() async {
        let rows = VisibleRows()
        let many = (0..<20_000).map { item("file \($0)") }
        rows.update(items: many, proposals: [:], filter: .all, sort: byName)
        rows.update(items: [item("only")], proposals: [:], filter: .all, sort: byName)
        await rows.waitUntilCurrent()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(rows.items.map(\.name), ["only"], "a slower, older request never replaces a newer one")
    }

    /// During a scan a new batch arrives every tenth of a second: requests made while a sort runs
    /// are merged into one, so sorts never pile up.
    func testRequestsDuringASortAreMerged() async {
        let rows = VisibleRows()
        var list = (0..<30_000).map { item("file \($0)") }
        for step in 0..<20 {
            list.append(item("extra \(step)"))
            rows.update(items: list, proposals: [:], filter: .all, sort: byName)
        }
        await rows.waitUntilCurrent()
        XCTAssertLessThanOrEqual(rows.sortsRun, 2)
        XCTAssertEqual(rows.items.count, 30_020, "the newest list is the one shown")
    }

    func testTheFirstRowsShowAtOnce() {
        let rows = VisibleRows()
        rows.update(items: [item("b"), item("a")], proposals: [:], filter: .all, sort: byName)
        XCTAssertEqual(rows.items.count, 2, "small lists are shown without waiting")
    }
}
