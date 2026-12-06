import XCTest
import FileCore
@testable import RenameEngine

final class CollisionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("renamer-collide-\(UUID().uuidString)")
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

    private func resolve(_ proposals: [RenameProposal], _ policy: CollisionPolicy = .parenthesised,
                         caseInsensitive: Bool = true, rules: [PathRule] = []) -> [RenameProposal] {
        Validator.validate(proposals, protected: ProtectedPaths(rules: rules), collisions: policy,
                           caseInsensitive: { _ in caseInsensitive })
    }

    func testDistinguisherAddsNumbers() throws {
        let result = resolve([proposal(try item("a.jpg"), "x.jpg"), proposal(try item("b.jpg"), "x.jpg"),
                              proposal(try item("c.jpg"), "x.jpg")])
        XCTAssertEqual(result.map(\.newName), ["x.jpg", "x (2).jpg", "x (3).jpg"])
        XCTAssertEqual(result.map(\.status), [.ok, .ok, .ok])
        XCTAssertEqual(result.map(\.distinguisher), [nil, " (2)", " (3)"])
    }

    func testDistinguisherSkipsTakenNames() throws {
        _ = try item("x (2).jpg")
        let result = resolve([proposal(try item("a.jpg"), "x.jpg"), proposal(try item("b.jpg"), "x.jpg")])
        XCTAssertEqual(result.map(\.newName), ["x.jpg", "x (3).jpg"])
    }

    func testDistinguisherSkipsAnotherFilesNewName() throws {
        let result = resolve([proposal(try item("a.jpg"), "x.jpg"), proposal(try item("b.jpg"), "x.jpg"),
                              proposal(try item("c.jpg"), "x (2).jpg")])
        XCTAssertEqual(result.map(\.newName), ["x.jpg", "x (3).jpg", "x (2).jpg"])
        XCTAssertTrue(result.allSatisfy { $0.status == .ok })
    }

    func testExistingFileForcesDistinguisherOnFirst() throws {
        _ = try item("x.jpg")
        let result = resolve([proposal(try item("a.jpg"), "x.jpg")])
        XCTAssertEqual(result[0].newName, "x (2).jpg")
        XCTAssertEqual(result[0].status, .ok)
    }

    func testCaseOnlyCollisionIsResolved() throws {
        let result = resolve([proposal(try item("p.jpg"), "A.jpg"), proposal(try item("q.jpg"), "a.jpg")])
        XCTAssertEqual(result.map(\.newName), ["A.jpg", "a (2).jpg"])
        let sensitive = resolve([proposal(try item("r.jpg"), "B.jpg"), proposal(try item("s.jpg"), "b.jpg")],
                                caseInsensitive: false)
        XCTAssertEqual(sensitive.map(\.newName), ["B.jpg", "b.jpg"])
    }

    func testStyles() throws {
        let underscore = resolve([proposal(try item("a.jpg"), "x.jpg"), proposal(try item("b.jpg"), "x.jpg")], .underscore)
        XCTAssertEqual(underscore.map(\.newName), ["x.jpg", "x_2.jpg"])
        let letter = resolve([proposal(try item("c.jpg"), "y.jpg"), proposal(try item("d.jpg"), "y.jpg"),
                              proposal(try item("e.jpg"), "y.jpg")], .letter)
        XCTAssertEqual(letter.map(\.newName), ["y.jpg", "y (b).jpg", "y (c).jpg"])
    }

    func testFoldersGetItAtTheEnd() throws {
        let result = resolve([proposal(try item("one.d", directory: true), "v1.2"),
                              proposal(try item("two.d", directory: true), "v1.2")])
        XCTAssertEqual(result.map(\.newName), ["v1.2", "v1.2 (2)"])
    }

    func testNoExtension() throws {
        let result = resolve([proposal(try item("a"), "x"), proposal(try item("b"), "x"), proposal(try item("c"), ".env"),
                              proposal(try item("d"), ".env")])
        XCTAssertEqual(result.map(\.newName), ["x", "x (2)", ".env", ".env (2)"])
    }

    func testReportKeepsTodaysError() throws {
        let result = resolve([proposal(try item("a.jpg"), "x.jpg"), proposal(try item("b.jpg"), "x.jpg")], .report)
        guard case let .error(message) = result[1].status else { return XCTFail("collision allowed") }
        XCTAssertTrue(message.hasPrefix("Same new name as"))
        XCTAssertNil(result[1].distinguisher)
    }

    /// A protected file is rejected and keeps its name; the others are worked out again around it.
    func testRejectionKeepsTheOthersUnique() throws {
        let locked = try item("a.jpg")
        let rules = [PathRule(path: locked.url.path, kind: .deny)]
        let free = try item("b.jpg")
        let result = resolve([proposal(locked, "x.jpg"), proposal(free, "x.jpg")], rules: rules)
        guard case .error = result[0].status else { return XCTFail("protected file renamed") }
        XCTAssertEqual(result[1].status, .ok)
        XCTAssertEqual(result[1].newName, "x.jpg")
    }

    func testOlderPipelinesDecodeWithReport() throws {
        let json = #"{"steps":[],"sort":"naturalName","ascending":true}"#
        XCTAssertEqual(try JSONDecoder().decode(Pipeline.self, from: Data(json.utf8)).collisions, .report)
    }

    func testManyFilesWithOneNameResolveQuickly() throws {
        let proposals = try (0..<3_000).map { proposal(try item("f\($0).jpg"), "Holiday.jpg") }
        let start = Date()
        let result = resolve(proposals)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "each file searched again from (2)")
        XCTAssertEqual(Set(result.map(\.newName)).count, 3_000)
        XCTAssertEqual(result.last?.newName, "Holiday (3000).jpg")
    }
}
