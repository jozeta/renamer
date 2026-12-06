import XCTest
@testable import DuplicateEngine
@testable import FileCore

final class IgnoredMatchesTests: XCTestCase {
    private func item(_ path: String) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent, parentName: url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: false, isPackage: false, isSymlink: false, isHidden: false, size: 10,
                        created: nil, modified: nil, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    private func identical(_ paths: [String]) -> DuplicateGroup {
        DuplicateGroup(kind: .identical, files: paths.map(item), score: 100, evidence: [])
    }

    func testPairsIgnoreOrder() {
        XCTAssertEqual(IgnoredPair("/b", "/a"), IgnoredPair("/a", "/b"))
        var ignored = IgnoredMatches()
        ignored.add([IgnoredPair("/a", "/b"), IgnoredPair("/b", "/a")])
        XCTAssertEqual(ignored.pairs.count, 1)
    }

    func testTheOldestGoPastTheLimit() {
        var ignored = IgnoredMatches()
        ignored.add((0..<(IgnoredMatches.limit + 2)).map { IgnoredPair("/x\($0)", "/y") })
        XCTAssertEqual(ignored.pairs.count, IgnoredMatches.limit)
        XCTAssertEqual(ignored.pairs.first, IgnoredPair("/x2", "/y"))
    }

    func testDismissingAGroupHidesIt() {
        let group = identical(["/a.jpg", "/b.jpg"])
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatches.pairs(dismissing: group))
        let (groups, hidden) = ignored.apply(to: [group])
        XCTAssertTrue(groups.isEmpty)
        XCTAssertEqual(hidden, 1)
    }

    func testDismissingOneFileLeavesTheRest() {
        let group = identical(["/a.jpg", "/b.jpg", "/c.jpg"])
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatches.pairs(dismissing: URL(fileURLWithPath: "/c.jpg"), in: group))
        let (groups, hidden) = ignored.apply(to: [group])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].files.map(\.url.path), ["/a.jpg", "/b.jpg"])
        XCTAssertEqual(groups[0].id, group.id, "the group keeps its id")
        XCTAssertEqual(hidden, 1)
    }

    func testUnrelatedGroupsAreUntouched() {
        let group = identical(["/a.jpg", "/b.jpg"])
        var ignored = IgnoredMatches()
        ignored.add([IgnoredPair("/a.jpg", "/z.jpg")])
        let (groups, hidden) = ignored.apply(to: [group])
        XCTAssertEqual(groups.map(\.id), [group.id])
        XCTAssertEqual(hidden, 0)
    }

    func testHeuristicChainIsSplit() {
        let (first, second, third) = (item("/a1.jpg"), item("/a2.jpg"), item("/a3.jpg"))
        let pairs = [PairScore(first: first.url, second: second.url, score: 90, evidence: []),
                     PairScore(first: second.url, second: third.url, score: 70, evidence: [])]
        let group = DuplicateGroup(kind: .likelyRelated, files: [first, second, third], score: 70, evidence: [], pairs: pairs)
        var ignored = IgnoredMatches()
        ignored.add([IgnoredPair("/a2.jpg", "/a3.jpg")])
        let (groups, _) = ignored.apply(to: [group])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].files.map(\.url.path), ["/a1.jpg", "/a2.jpg"])
        XCTAssertEqual(groups[0].score, 90)
    }

    func testRoundTripAndDamagedData() throws {
        var ignored = IgnoredMatches()
        ignored.add([IgnoredPair("/a", "/b")])
        XCTAssertEqual(IgnoredMatches.decode(ignored.encoded()), ignored)
        XCTAssertNil(IgnoredMatches.decode(Data("not json".utf8)))
    }
}
