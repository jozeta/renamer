import XCTest
@testable import RenamerCore

final class RenamerCoreTests: XCTestCase {
    func testGreeting() {
        XCTAssertEqual(greeting(for: "Johan"), "Hello, Johan!")
    }
}
