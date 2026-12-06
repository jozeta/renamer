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
        XCTAssertEqual(QuickLook.previewable(items).map(\.path), ["/a.jpg", "/folder"],
                       "folders preview like in Finder; placeholders would download")
    }

    func testOrderFollowsTheList() {
        XCTAssertEqual(QuickLook.previewable([item("/b.jpg"), item("/a.jpg")]).map(\.path), ["/b.jpg", "/a.jpg"])
    }

    @MainActor
    func testASelectionIsNotReadWhileThePanelIsClosed() {
        var read = false
        QuickLook.shared.offer {
            read = true
            return []
        }
        XCTAssertFalse(read, "selecting 100,000 rows must not walk them on the main thread")
    }
}
