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

    private func chain() -> DuplicateGroup {
        let (first, second, third) = (item("/a1.jpg"), item("/a2.jpg"), item("/a3.jpg"))
        let pairs = [PairScore(first: first.url, second: second.url, score: 90, evidence: []),
                     PairScore(first: second.url, second: third.url, score: 70, evidence: [])]
        return DuplicateGroup(kind: .likelyRelated, files: [first, second, third], score: 70, evidence: [], pairs: pairs)
    }

    func testTheSameDismissalIsStoredOnce() {
        var ignored = IgnoredMatches()
        XCTAssertTrue(ignored.add(IgnoredMatch(group: identical(["/b", "/a"]))))
        XCTAssertTrue(ignored.add(IgnoredMatch(group: identical(["/a", "/b"]))))
        XCTAssertEqual(ignored.entries.count, 1)
    }

    func testDismissingALargeGroupIsOneEntryAndKeepsOlderOnes() {
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(group: identical(["/old1", "/old2"])))
        let big = identical((0..<2_000).map { "/big/\($0)" })
        ignored.add(IgnoredMatch(group: big))
        XCTAssertEqual(ignored.entries.count, 2, "one entry per dismissal, not one per pair")
        let start = Date()
        let (groups, hidden) = ignored.apply(to: [big, identical(["/old1", "/old2"])])
        XCTAssertTrue(groups.isEmpty)
        XCTAssertEqual(hidden, 2)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func testTheOldestGoPastThePathLimit() {
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(group: identical(["/first1", "/first2"])))
        let half = IgnoredMatches.maximumPaths / 2
        ignored.add(IgnoredMatch(group: identical((0..<half).map { "/x\($0)" })))
        ignored.add(IgnoredMatch(group: identical((0..<half).map { "/y\($0)" })))
        XCTAssertEqual(ignored.entries.count, 2)
        XCTAssertFalse(ignored.entries.contains { $0.paths.contains("/first1") })
        XCTAssertFalse(ignored.add(IgnoredMatch(group: identical((0...IgnoredMatches.maximumPaths).map { "/z\($0)" }))),
                       "a dismissal larger than the whole list is refused")
    }

    func testDismissingAGroupHidesIt() {
        let group = identical(["/a.jpg", "/b.jpg"])
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(group: group))
        let (groups, hidden) = ignored.apply(to: [group])
        XCTAssertTrue(groups.isEmpty)
        XCTAssertEqual(hidden, 1)
    }

    func testDismissingOneFileLeavesTheRest() {
        let group = identical(["/a.jpg", "/b.jpg", "/c.jpg"])
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(file: URL(fileURLWithPath: "/c.jpg"), in: group))
        let (groups, hidden) = ignored.apply(to: [group])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].files.map(\.url.path), ["/a.jpg", "/b.jpg"])
        XCTAssertEqual(groups[0].id, group.id, "the group keeps its id")
        XCTAssertEqual(hidden, 1)
    }

    func testAGroupDismissalOnlyCoversItsOwnFiles() {
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(group: identical(["/a.jpg", "/b.jpg"])))
        let later = identical(["/a.jpg", "/c.jpg"])
        let (groups, hidden) = ignored.apply(to: [later])
        XCTAssertEqual(groups.map(\.id), [later.id])
        XCTAssertEqual(hidden, 0)
    }

    func testHeuristicChainIsSplitAndKeepsItsId() {
        let group = chain()
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(file: URL(fileURLWithPath: "/a3.jpg"), in: group))
        let (groups, _) = ignored.apply(to: [group])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].files.map(\.url.path), ["/a1.jpg", "/a2.jpg"])
        XCTAssertEqual(groups[0].score, 90)
        XCTAssertEqual(groups[0].id, group.id, "the selected group stays selected")
    }

    func testRoundTripAndDamagedData() throws {
        var ignored = IgnoredMatches()
        ignored.add(IgnoredMatch(group: identical(["/a", "/b"])))
        ignored.add(IgnoredMatch(file: URL(fileURLWithPath: "/a"), in: identical(["/a", "/c"])))
        XCTAssertEqual(IgnoredMatches.decode(ignored.encoded()), ignored)
        XCTAssertNil(IgnoredMatches.decode(Data("not json".utf8)))
    }
}
