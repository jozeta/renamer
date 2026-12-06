import XCTest
@testable import FileCore

final class AppDataFileTests: XCTestCase {
    private var temp: TempDir!

    override func setUp() { temp = TempDir() }
    override func tearDown() { temp.remove() }

    func testMissingFileIsEmpty() throws {
        let file = AppDataFile(url: temp.url.appendingPathComponent("none/x.json"), maximumSize: 100)
        XCTAssertNil(try file.load().get())
    }

    func testSaveCreatesTheFolderAndLoadReadsIt() throws {
        let file = AppDataFile(url: temp.url.appendingPathComponent("new/folder/x.json"), maximumSize: 100)
        try file.save(Data("hello".utf8))
        XCTAssertEqual(try file.load().get(), Data("hello".utf8))
    }

    func testTooLargeIsRefused() throws {
        let url = temp.url.appendingPathComponent("big.json")
        try Data(repeating: 1, count: 200).write(to: url)
        let file = AppDataFile(url: url, maximumSize: 100)
        XCTAssertEqual(file.load().failure, .tooLarge)
    }
}

private extension Result {
    var failure: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
