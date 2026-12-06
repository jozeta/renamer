import XCTest
@testable import FileCore
import DuplicateEngine
@testable import Renamer

final class CompareDetailsTests: XCTestCase {
    private func item(_ path: String, size: Int64 = 10, modified: Date? = nil) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent, parentName: url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: false, isPackage: false, isSymlink: false, isHidden: false, size: size,
                        created: nil, modified: modified, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    private func row(_ rows: [CompareDetails.Row], _ label: String) throws -> CompareDetails.Row {
        try XCTUnwrap(rows.first { $0.id == label }, "no \(label) row")
    }

    func testRowsFlagWhatDiffers() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = item("/A/x.jpg", size: 100, modified: date)
        let second = item("/B/x.jpg", size: 100, modified: date.addingTimeInterval(3_600))
        var metadata = ImageMetadata()
        metadata.pixelWidth = 4_000
        metadata.pixelHeight = 3_000
        metadata.cameraModel = "X100"
        let rows = CompareDetails.rows([first, second], metadata: [first.url: metadata, second.url: nil])
        XCTAssertFalse(try row(rows, "Size").differs)
        XCTAssertTrue(try row(rows, "Modified").differs)
        XCTAssertTrue(try row(rows, "Folder").differs)
        XCTAssertEqual(try row(rows, "Dimensions").values, ["4000 × 3000", "—"])
        XCTAssertEqual(try row(rows, "Camera").values, ["X100", "—"])
        XCTAssertEqual(try row(rows, "Created").values, ["—", "—"])
        XCTAssertFalse(try row(rows, "Created").differs)
    }

    func testRowsWithoutAnyImageDetailsAreLeftOut() {
        let rows = CompareDetails.rows([item("/a.txt"), item("/b.txt")], metadata: [:])
        XCTAssertFalse(rows.contains { $0.id == "Camera" || $0.id == "Dimensions" || $0.id == "Captured" })
        XCTAssertTrue(rows.contains { $0.id == "Size" })
    }

    func testFilesPutTheKeeperFirstAndShowAtMostFour() {
        let files = (1...6).map { item("/f\($0).jpg") }
        let group = DuplicateGroup(kind: .identical, files: files, score: 100, evidence: [])
        let shown = CompareDetails.files(for: group, selected: [], keeper: files[4].url)
        XCTAssertEqual(shown.map(\.name), ["f5.jpg", "f1.jpg", "f2.jpg", "f3.jpg"])
    }

    func testFilesUseTheSelectedRowsWhenTwoToFourAreSelected() {
        let files = (1...6).map { item("/f\($0).jpg") }
        let group = DuplicateGroup(kind: .identical, files: files, score: 100, evidence: [])
        let chosen: Set<URL> = [files[5].url, files[2].url]
        XCTAssertEqual(CompareDetails.files(for: group, selected: chosen, keeper: files[0].url).map(\.name), ["f3.jpg", "f6.jpg"])
        let one: Set<URL> = [files[5].url]
        XCTAssertEqual(CompareDetails.files(for: group, selected: one, keeper: nil).count, 4, "one row isn't a comparison")
    }
}
