import XCTest
import FileCore
@testable import Renamer

@MainActor
final class FileListModelTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("renamer-model-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeFile(_ name: String, bytes: Int) {
        FileManager.default.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data(count: bytes))
    }

    private func waitUntilIdle(_ model: FileListModel, timeout: TimeInterval = 10) async {
        let deadline = Date().addingTimeInterval(timeout)
        while model.isScanning && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func testAddingAFolderListsItsFiles() async {
        makeFile("a.txt", bytes: 1)
        makeFile("b.txt", bytes: 2)
        makeFile("c.txt", bytes: 3)
        let model = FileListModel()
        model.add([folder], options: ScanOptions())
        XCTAssertTrue(model.isScanning)
        await waitUntilIdle(model)
        XCTAssertEqual(model.items.map(\.name).sorted(), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(model.totalSize, 6)
        guard case .finished(let progress) = model.state else { return XCTFail("expected finished, got \(model.state)") }
        XCTAssertEqual(progress.filesFound, 3)
    }

    func testAddingTwiceDoesNotDuplicate() async {
        makeFile("a.txt", bytes: 1)
        let model = FileListModel()
        model.add([folder], options: ScanOptions())
        await waitUntilIdle(model)
        model.add([folder], options: ScanOptions())
        await waitUntilIdle(model)
        XCTAssertEqual(model.items.count, 1)
    }

    func testAddingDuringAScanKeepsTheEarlierScan() async throws {
        let big = folder.appendingPathComponent("big")
        try FileManager.default.createDirectory(at: big, withIntermediateDirectories: true)
        for index in 0..<5_000 {
            FileManager.default.createFile(atPath: big.appendingPathComponent("f\(index)").path, contents: nil)
        }
        makeFile("extra.txt", bytes: 1)
        let model = FileListModel()
        model.add([big], options: ScanOptions())
        model.add([folder.appendingPathComponent("extra.txt")], options: ScanOptions())
        await waitUntilIdle(model, timeout: 30)
        XCTAssertEqual(model.items.count, 5_001)
    }

    func testRemoveAndClear() async {
        makeFile("a.txt", bytes: 1)
        makeFile("b.txt", bytes: 1)
        let model = FileListModel()
        model.add([folder], options: ScanOptions())
        await waitUntilIdle(model)
        let first = model.items[0].id
        model.remove([first])
        XCTAssertEqual(model.items.count, 1)
        XCTAssertFalse(model.items.contains { $0.id == first })
        XCTAssertEqual(model.totalSize, 1)
        model.clear()
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.state, .idle)
    }

    func testIssuesAreCollected() async {
        let model = FileListModel()
        model.add([folder.appendingPathComponent("missing")], options: ScanOptions())
        await waitUntilIdle(model)
        XCTAssertEqual(model.issues.count, 1)
    }

    func testCancelStopsScanning() async {
        for index in 0..<20_000 {
            FileManager.default.createFile(atPath: folder.appendingPathComponent("f\(index)").path, contents: nil)
        }
        let model = FileListModel()
        model.add([folder], options: ScanOptions())
        model.cancel()
        XCTAssertFalse(model.isScanning)
        let countAfterCancel = model.items.count
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.items.count, countAfterCancel, "no items arrive after cancelling")
    }

    func testReplaceHandlesASwapAndKeepsTheOrder() async throws {
        makeFile("a.txt", bytes: 1)
        makeFile("b.txt", bytes: 2)
        makeFile("c.txt", bytes: 3)
        let model = FileListModel()
        model.add([folder], options: ScanOptions())
        await waitUntilIdle(model)
        let order = model.items.map(\.name)
        let urlA = folder.appendingPathComponent("a.txt")
        let urlB = folder.appendingPathComponent("b.txt")
        let before = model.revision
        // Pretend a and b swapped names: each old URL now holds the other file.
        let itemA = try XCTUnwrap(model.items.first { $0.name == "a.txt" })
        let itemB = try XCTUnwrap(model.items.first { $0.name == "b.txt" })
        model.replace([itemA.url.path: try FileItem.load(urlB), itemB.url.path: try FileItem.load(urlA)])
        XCTAssertEqual(model.items.count, 3)
        XCTAssertEqual(Set(model.items.map(\.name)), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(model.items.map(\.name).firstIndex(of: "c.txt"), order.firstIndex(of: "c.txt"))
        XCTAssertGreaterThan(model.revision, before)
    }

    func testReplaceWithNothingRemovesTheItem() async throws {
        makeFile("a.txt", bytes: 1)
        let model = FileListModel()
        model.add([folder], options: ScanOptions())
        await waitUntilIdle(model)
        let gone: [String: FileItem?] = [try XCTUnwrap(model.items.first).url.path: nil]
        model.replace(gone)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.totalSize, 0)
    }
}
