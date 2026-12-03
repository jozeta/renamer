import XCTest
@testable import RenameEngine

final class NameDiffTests: XCTestCase {
    func testChangedPrefix() {
        XCTAssertEqual(NameDiff.between("IMG_1.jpg", "img_1.jpg").parts,
                       [.removed("IMG"), .added("img"), .same("_1.jpg")])
    }

    func testInsertion() {
        XCTAssertEqual(NameDiff.between("a.txt", "a_001.txt").parts, [.same("a"), .added("_001"), .same(".txt")])
    }

    func testIdentical() {
        XCTAssertEqual(NameDiff.between("a.txt", "a.txt").parts, [.same("a.txt")])
    }

    func testRebuildsBothNames() {
        let diff = NameDiff.between("Holiday 2024.JPG", "2024-holiday.jpg")
        XCTAssertEqual(diff.oldText, "Holiday 2024.JPG")
        XCTAssertEqual(diff.newText, "2024-holiday.jpg")
    }
}
