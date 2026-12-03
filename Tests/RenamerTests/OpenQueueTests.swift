import XCTest
@testable import Renamer

@MainActor
final class OpenQueueTests: XCTestCase {
    func testURLsWaitUntilDrained() {
        let queue = OpenQueue()
        let first = URL(fileURLWithPath: "/tmp/a")
        let second = URL(fileURLWithPath: "/tmp/b")
        queue.enqueue([first])
        queue.enqueue([second])
        XCTAssertEqual(queue.pending, [first, second])
        XCTAssertEqual(queue.drain(), [first, second])
        XCTAssertTrue(queue.pending.isEmpty)
        XCTAssertEqual(queue.drain(), [])
    }

    func testIgnoresNonFileURLs() {
        let queue = OpenQueue()
        queue.enqueue([URL(string: "https://example.com")!, URL(fileURLWithPath: "/tmp/a")])
        XCTAssertEqual(queue.drain(), [URL(fileURLWithPath: "/tmp/a")])
    }
}
