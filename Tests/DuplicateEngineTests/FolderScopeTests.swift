import XCTest
@testable import DuplicateEngine
@testable import FileCore

final class FolderScopeTests: XCTestCase {
    private func item(_ path: String) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent, parentName: url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: false, isPackage: false, isSymlink: false, isHidden: false, size: 10,
                        created: nil, modified: nil, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    private let scope = FolderScope(roots: [URL(fileURLWithPath: "/A"), URL(fileURLWithPath: "/B"),
                                            URL(fileURLWithPath: "/A/Inner")])

    func testDeepestRootWins() {
        XCTAssertEqual(scope.root(of: url("/A/Inner/x.jpg"))?.path, "/A/Inner")
        XCTAssertEqual(scope.root(of: url("/A/x.jpg"))?.path, "/A")
        XCTAssertEqual(scope.root(of: url("/AB/x.jpg"))?.path, nil)
    }

    func testIdenticalGroupInOneFolderIsDropped() {
        let group = DuplicateGroup(kind: .identical, files: [item("/A/1.jpg"), item("/A/sub/2.jpg")], score: 100, evidence: [])
        XCTAssertTrue(scope.betweenFolders([group]).isEmpty)
    }

    func testIdenticalGroupAcrossFoldersIsKeptWhole() {
        let group = DuplicateGroup(kind: .identical, files: [item("/A/1.jpg"), item("/A/2.jpg"), item("/B/1.jpg")],
                                   score: 100, evidence: [])
        let kept = scope.betweenFolders([group])
        XCTAssertEqual(kept.map(\.id), [group.id])
        XCTAssertEqual(kept[0].files.count, 3)
    }

    func testNestedRootCountsAsAnotherFolder() {
        let group = DuplicateGroup(kind: .identical, files: [item("/A/1.jpg"), item("/A/Inner/1.jpg")], score: 100, evidence: [])
        XCTAssertEqual(scope.betweenFolders([group]).count, 1)
    }

    func testHeuristicGroupKeepsOnlyPairsAcrossFolders() {
        let (first, second, third) = (item("/A/x1.jpg"), item("/A/x2.jpg"), item("/B/x3.jpg"))
        let pairs = [PairScore(first: first.url, second: second.url, score: 90, evidence: []),
                     PairScore(first: second.url, second: third.url, score: 70, evidence: [])]
        let group = DuplicateGroup(kind: .likelyRelated, files: [first, second, third], score: 70, evidence: [], pairs: pairs)
        let kept = scope.betweenFolders([group])
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(Set(kept[0].files.map(\.url.path)), ["/A/x2.jpg", "/B/x3.jpg"])
        XCTAssertEqual(kept[0].kind, .likelyRelated)
        XCTAssertEqual(kept[0].score, 70)
    }
}
