import XCTest
import FileCore
@testable import RenameEngine

final class ValidationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-validate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func item(_ path: String, directory: Bool = false) throws -> FileItem {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: directory ? url : url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        if !directory { FileManager.default.createFile(atPath: url.path, contents: nil) }
        return try FileItem.load(url)
    }

    private func proposal(_ item: FileItem, _ newName: String) -> RenameProposal {
        RenameProposal(item: item, newName: newName, status: newName == item.name ? .unchanged : .ok)
    }

    private func validate(_ proposals: [RenameProposal], caseInsensitive: Bool = true,
                          rules: [PathRule] = []) -> [RenameProposal] {
        Validator.validate(proposals, protected: ProtectedPaths(rules: rules), caseInsensitive: { _ in caseInsensitive })
    }

    private func isError(_ proposal: RenameProposal) -> Bool {
        if case .error = proposal.status { return true }
        return false
    }

    func testTwoFilesWithTheSameNewNameCollide() throws {
        let result = validate([proposal(try item("a.txt"), "b.txt"), proposal(try item("c.txt"), "b.txt")])
        XCTAssertTrue(result.allSatisfy(isError))
    }

    func testSwapIsAllowed() throws {
        let result = validate([proposal(try item("a.txt"), "b.txt"), proposal(try item("b.txt"), "a.txt")])
        XCTAssertEqual(result.map(\.status), [.ok, .ok])
    }

    func testCaseOnlyCollisionOnCaseInsensitiveVolume() throws {
        let proposals = [proposal(try item("x.txt"), "X.TXT"), proposal(try item("y.txt"), "x.txt")]
        XCTAssertTrue(validate(proposals, caseInsensitive: true).allSatisfy(isError))
        XCTAssertEqual(validate(proposals, caseInsensitive: false).map(\.status), [.ok, .ok])
    }

    func testNormalizationOnlyCollision() throws {
        let proposals = [proposal(try item("one.txt"), "M\u{E4}rta.txt"), proposal(try item("two.txt"), "Ma\u{308}rta.txt")]
        XCTAssertTrue(validate(proposals, caseInsensitive: false).allSatisfy(isError))
    }

    func testExistingFileOutsideTheBatch() throws {
        _ = try item("taken.txt")
        let result = validate([proposal(try item("a.txt"), "taken.txt")])
        guard case .error(let message) = result[0].status else { return XCTFail("expected error") }
        XCTAssertTrue(message.contains("taken.txt"))
    }

    func testExistingFileWithOtherCaseOutsideTheBatch() throws {
        _ = try item("Taken.txt")
        XCTAssertTrue(isError(validate([proposal(try item("a.txt"), "taken.txt")], caseInsensitive: true)[0]))
    }

    func testCaseOnlyRenameOfOneFileIsFine() throws {
        let result = validate([proposal(try item("photo.jpg"), "Photo.jpg")])
        XCTAssertEqual(result[0].status, .ok)
    }

    func testInvalidNames() throws {
        let file = try item("a.txt")
        for bad in ["", "x/y", String(repeating: "é", count: 128)] {
            XCTAssertTrue(isError(validate([proposal(file, bad)])[0]), bad)
        }
    }

    func testProtectedItems() throws {
        let file = try item("Keep/a.txt")
        let rules = [PathRule(path: root.appendingPathComponent("Keep").path, kind: .deny)]
        XCTAssertTrue(isError(validate([proposal(file, "b.txt")], rules: rules)[0]))
    }

    func testFolderAndItsContentsInOneBatch() throws {
        let folder = try item("Trip", directory: true)
        let child = try item("Trip/a.txt")
        let result = validate([proposal(folder, "Trip 2024"), proposal(child, "b.txt")])
        XCTAssertTrue(result.allSatisfy(isError))
    }

    func testWarnings() throws {
        let result = validate([proposal(try item("a.txt"), ".a.txt"), proposal(try item("b.txt"), "b:c.txt")])
        XCTAssertEqual(result.map(\.status), [.ok, .ok])
        XCTAssertTrue(result[0].warnings.contains { $0.contains("hidden") })
        XCTAssertTrue(result[1].warnings.contains { $0.contains("“/”") })
    }

    func testUnchangedRowsStayUnchangedAndEarlierErrorsStay() throws {
        let same = try item("same.txt")
        var broken = proposal(try item("x.txt"), "y.txt")
        broken.status = .error("Step 1: bad")
        let result = validate([proposal(same, "same.txt"), broken])
        XCTAssertEqual(result[0].status, .unchanged)
        XCTAssertEqual(result[1].status, .error("Step 1: bad"))
    }

    func testUnchangedFileBlocksATargetName() throws {
        // "b.txt" stays as it is, so nothing else may take that name.
        let result = validate([proposal(try item("a.txt"), "b.txt"), proposal(try item("b.txt"), "b.txt")])
        XCTAssertTrue(isError(result[0]))
        XCTAssertEqual(result[1].status, .unchanged)
    }

    /// Review finding: a name is only freed when its holder really is renamed.
    func testANameHeldByARejectedRenameIsNotFree() throws {
        let result = validate([proposal(try item("x.txt"), "y.txt"), proposal(try item("y.txt"), "a/b.txt")])
        XCTAssertTrue(result.allSatisfy(isError), "\(result.map(\.status))")
    }

    func testRejectionsCascadeAlongAChain() throws {
        let result = validate([proposal(try item("p.txt"), "q.txt"), proposal(try item("q.txt"), "r.txt"),
                               proposal(try item("r.txt"), "")])
        XCTAssertTrue(result.allSatisfy(isError), "\(result.map(\.status))")
    }
}
