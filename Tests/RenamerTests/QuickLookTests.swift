import XCTest
@testable import FileCore
@testable import Renamer

final class QuickLookTests: XCTestCase {
    private func item(_ path: String, placeholder: Bool = false, folder: Bool = false) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent, parentName: url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: folder, isPackage: false, isSymlink: false, isHidden: false, size: 10,
                        created: nil, modified: nil, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: placeholder)
    }

    func testCloudPlaceholdersAreNeverPreviewed() {
        let items = [item("/a.jpg"), item("/cloud.jpg", placeholder: true), item("/folder", folder: true)]
        let urls = QuickLook.previewable(items) { _ in true }
        XCTAssertEqual(urls.map(\.path), ["/a.jpg", "/folder"], "folders preview like in Finder; placeholders would download")
    }

    func testMissingFilesAreLeftOut() {
        let urls = QuickLook.previewable([item("/a.jpg"), item("/gone.jpg")]) { $0.path != "/gone.jpg" }
        XCTAssertEqual(urls.map(\.path), ["/a.jpg"])
    }

    func testOrderFollowsTheList() {
        let urls = QuickLook.previewable([item("/b.jpg"), item("/a.jpg")]) { _ in true }
        XCTAssertEqual(urls.map(\.path), ["/b.jpg", "/a.jpg"])
    }
}
