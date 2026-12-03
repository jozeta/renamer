import XCTest
@testable import DuplicateEngine
@testable import FileCore

final class SelectionTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    private func item(_ path: String, size: Int64 = 10, modified: Date? = nil, created: Date? = nil) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent, parentName: url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: false, isPackage: false, isSymlink: false, isHidden: false, size: size,
                        created: created, modified: modified, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    private func group(_ files: [FileItem], kind: MatchKind = .identical) -> DuplicateGroup {
        DuplicateGroup(kind: kind, files: files, score: kind == .identical ? 100 : 80, evidence: [])
    }

    /// Three files: old and short, new and large, middle in a Backup folder.
    private lazy var fixture: DuplicateGroup = group([
        item("/Photos/a.jpg", size: 10, modified: day),
        item("/Photos/Exports/Large/a.jpg", size: 30, modified: day.addingTimeInterval(200)),
        item("/Backup/old/a copy.jpg", size: 20, modified: day.addingTimeInterval(100)),
    ])

    private func keeper(_ rules: [SelectionRule], _ group: DuplicateGroup? = nil) -> String {
        Selection.keeper(in: group ?? fixture, rules: rules).path
    }

    func testEachRulePicksItsKeeper() {
        XCTAssertEqual(keeper([.keepOldest]), "/Photos/a.jpg")
        XCTAssertEqual(keeper([.keepNewest]), "/Photos/Exports/Large/a.jpg")
        XCTAssertEqual(keeper([.keepLargest]), "/Photos/Exports/Large/a.jpg")
        XCTAssertEqual(keeper([.keepSmallest]), "/Photos/a.jpg")
        XCTAssertEqual(keeper([.keepShortestPath]), "/Photos/a.jpg")
        XCTAssertEqual(keeper([.keepInFolders(["/Backup"])]), "/Backup/old/a copy.jpg")
        XCTAssertEqual(keeper([.keepInFolders(["/Nowhere", "/Photos/Exports"])]), "/Photos/Exports/Large/a.jpg")
        XCTAssertEqual(keeper([.keepMatching("*/Large/*")]), "/Photos/Exports/Large/a.jpg")
        XCTAssertEqual(keeper([.keepMatching("/Backup/???/*")]), "/Backup/old/a copy.jpg")
    }

    func testAFolderRuleMatchesWholeFolderNamesOnly() {
        // "/Photo" is not a folder of "/Photos/a.jpg".
        XCTAssertEqual(keeper([.keepInFolders(["/Photo"]), .keepLargest]), "/Photos/Exports/Large/a.jpg")
    }

    func testTiesFallToTheNextRuleThenTheShortestPath() {
        let tied = group([
            item("/x/longer/name.txt", size: 5, modified: day),
            item("/x/b.txt", size: 9, modified: day),
            item("/x/a.txt", size: 5, modified: day),
        ])
        XCTAssertEqual(keeper([.keepOldest, .keepSmallest], tied), "/x/a.txt")
        XCTAssertEqual(keeper([.keepOldest], tied), "/x/a.txt", "shortest path, then path order")
        XCTAssertEqual(keeper([.keepMatching("*.doc")], tied), "/x/a.txt", "a rule nothing matches decides nothing")
    }

    func testOldestUsesTheCreationDateWhenModifiedDatesTie() {
        let tied = group([
            item("/x/a.txt", modified: day, created: day.addingTimeInterval(10)),
            item("/x/bb.txt", modified: day, created: day),
        ])
        XCTAssertEqual(keeper([.keepOldest], tied), "/x/bb.txt")
    }

    func testFilesWithoutDatesAreNeverTheOldestOrNewest() {
        let undated = group([item("/x/a.txt"), item("/x/later.txt", modified: day)])
        XCTAssertEqual(keeper([.keepOldest], undated), "/x/later.txt")
        XCTAssertEqual(keeper([.keepNewest], undated), "/x/later.txt")
    }

    func testToRemoveIsEveryFileButTheKeeper() {
        let remove = Selection.toRemove(in: fixture, rules: [.keepOldest])
        XCTAssertEqual(remove.map(\.path).sorted(), ["/Backup/old/a copy.jpg", "/Photos/Exports/Large/a.jpg"])
    }

    func testToRemoveNeverTakesAWholeGroup() {
        let pair = group([item("/x/a.txt"), item("/x/b.txt")])
        XCTAssertEqual(Selection.toRemove(in: pair, rules: [.keepLargest]).count, 1)
        let single = group([item("/x/a.txt")])
        XCTAssertTrue(Selection.toRemove(in: single, rules: [.keepLargest]).isEmpty)
    }

    func testInvertingNeverSelectsEveryFile() {
        let pair = group([item("/x/a.txt"), item("/x/bb.txt")])
        let short = URL(fileURLWithPath: "/x/a.txt"), long = URL(fileURLWithPath: "/x/bb.txt")
        XCTAssertEqual(Selection.inverted([short], in: pair, rules: [.keepShortestPath]), [long])
        // Nothing selected: inverting would select both, so the keeper stays unselected.
        XCTAssertEqual(Selection.inverted([], in: pair, rules: [.keepShortestPath]), [long])
        XCTAssertEqual(Selection.inverted([short, long], in: pair, rules: [.keepShortestPath]), [])
    }

    func testSavingsCountEachSelectedFileOnce() {
        let shared = item("/x/a.txt", size: 100)
        let first = group([shared, item("/x/b.txt", size: 100)])
        let second = group([shared, item("/x/c.txt", size: 7)], kind: .likelyRelated)
        let selected: Set<URL> = [shared.url, URL(fileURLWithPath: "/x/c.txt")]
        XCTAssertEqual(Selection.size(of: selected, in: [first, second]), 107)
    }

    func testRulesRoundTripThroughJSON() throws {
        let rules: [SelectionRule] = [.keepInFolders(["/A", "/B"]), .keepMatching("*.raw"), .keepOldest]
        let data = try JSONEncoder().encode(rules)
        XCTAssertEqual(try JSONDecoder().decode([SelectionRule].self, from: data), rules)
    }

    func testRemovingFilesFromAGroupKeepsItsIdentity() throws {
        let files = [item("/x/a.txt"), item("/x/b.txt"), item("/x/c.txt")]
        let pairs = [PairScore(first: files[0].url, second: files[1].url, score: 80, evidence: []),
                     PairScore(first: files[1].url, second: files[2].url, score: 70, evidence: [])]
        let related = DuplicateGroup(kind: .likelyRelated, files: files, score: 70, evidence: [], pairs: pairs)
        let smaller = try XCTUnwrap(related.removing([files[2].url]))
        XCTAssertEqual(smaller.id, related.id)
        XCTAssertEqual(smaller.files.map(\.url.path), ["/x/a.txt", "/x/b.txt"])
        XCTAssertEqual(smaller.pairs.count, 1)
        XCTAssertEqual(smaller.score, 80, "the weakest remaining pair")
        XCTAssertNil(related.removing([files[0].url, files[1].url]), "one file is not a group")
    }

    func testRemovingFilesFromAResultDropsEmptiedGroupsAndRecountsTheSaving() {
        let copies = group([item("/x/a.txt", size: 10), item("/x/b.txt", size: 10), item("/x/c.txt", size: 10)])
        let pair = group([item("/y/a.txt", size: 5), item("/y/b.txt", size: 5)])
        let result = DuplicateResult(groups: [copies, pair], issues: [], warnings: [], filesCompared: 5,
                                     potentialSaving: 25, skippedPlaceholders: 0)
        let after = result.removing([URL(fileURLWithPath: "/x/c.txt"), URL(fileURLWithPath: "/y/b.txt")])
        XCTAssertEqual(after.groups.map(\.id), [copies.id])
        XCTAssertEqual(after.potentialSaving, 10)
        XCTAssertEqual(after.filesCompared, 5)
    }
}
