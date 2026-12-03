import XCTest
@testable import FileCore

final class NamePartsTests: XCTestCase {
    private func split(_ name: String, _ policy: ExtensionPolicy = .lastWithCompound) -> NameParts {
        NameParts.split(name, policy: policy)
    }

    func testSimpleExtension() {
        XCTAssertEqual(split("photo.jpg"), NameParts(stem: "photo", ext: "jpg"))
    }

    func testCompoundExtensionCountsAsOne() {
        XCTAssertEqual(split("archive.tar.gz"), NameParts(stem: "archive", ext: "tar.gz"))
        XCTAssertEqual(split("x.TAR.GZ"), NameParts(stem: "x", ext: "TAR.GZ"))
    }

    func testLastOnlyIgnoresCompoundList() {
        XCTAssertEqual(split("archive.tar.gz", .lastOnly), NameParts(stem: "archive.tar", ext: "gz"))
    }

    func testAfterFirstDot() {
        XCTAssertEqual(split("photo.backup.jpg", .afterFirstDot), NameParts(stem: "photo", ext: "backup.jpg"))
    }

    func testMultipleDotsDefaultUsesLastComponent() {
        XCTAssertEqual(split("photo.backup.jpg"), NameParts(stem: "photo.backup", ext: "jpg"))
    }

    func testLeadingDotIsNotAnExtension() {
        XCTAssertEqual(split(".zshrc"), NameParts(stem: ".zshrc", ext: ""))
        XCTAssertEqual(split(".zshrc", .afterFirstDot), NameParts(stem: ".zshrc", ext: ""))
        XCTAssertEqual(split(".hidden.txt"), NameParts(stem: ".hidden", ext: "txt"))
    }

    func testNoExtension() {
        XCTAssertEqual(split("README"), NameParts(stem: "README", ext: ""))
    }

    func testTrailingDotStaysInTheStem() {
        // So the parts rebuild the exact name: "report." must not become "report".
        XCTAssertEqual(split("name."), NameParts(stem: "name.", ext: ""))
        for policy in ExtensionPolicy.allCases {
            for name in ["name.", "a.b.", "x.tar.gz", ".zshrc", "README", "photo.backup.jpg"] {
                XCTAssertEqual(split(name, policy).filename, name, "\(name) with \(policy)")
            }
        }
    }

    func testUnicodeKeptExactly() {
        let parts = split("räksmörgås.txt")
        XCTAssertEqual(parts.stem, "räksmörgås")
        XCTAssertEqual(parts.ext, "txt")
    }

    func testFilenameRoundTrip() {
        XCTAssertEqual(NameParts(stem: "a", ext: "tar.gz").filename, "a.tar.gz")
        XCTAssertEqual(NameParts(stem: "README", ext: "").filename, "README")
    }
}
