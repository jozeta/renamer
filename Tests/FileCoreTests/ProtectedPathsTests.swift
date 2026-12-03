import XCTest
@testable import FileCore

final class ProtectedPathsTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)
    private lazy var defaults = ProtectedPaths(rules: ProtectedPaths.defaultRules(), home: home)

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    func testSystemFoldersAreProtected() {
        XCTAssertTrue(defaults.isProtected(url("/System/Library/CoreServices/Finder.app")))
        XCTAssertTrue(defaults.isProtected(url("/Applications")))
        XCTAssertTrue(defaults.isProtected(url("/usr/bin/true")))
    }

    func testUserLibraryIsProtected() {
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Library/Preferences/a.plist")))
    }

    func testCloudFoldersInsideLibraryAreAllowed() {
        XCTAssertFalse(defaults.isProtected(url("/Users/test/Library/Mobile Documents/com~apple~CloudDocs/a.txt")))
        XCTAssertFalse(defaults.isProtected(url("/Users/test/Library/CloudStorage/Dropbox/a.jpg")))
    }

    func testOrdinaryUserFilesAreNotProtected() {
        XCTAssertFalse(defaults.isProtected(url("/Users/test/Pictures/a.jpg")))
    }

    func testMatchesWholeComponentsOnly() {
        XCTAssertFalse(defaults.isProtected(url("/Users/test/LibraryX/a")))
        XCTAssertFalse(defaults.isProtected(url("/Systemic/a")))
    }

    func testContentsOfLibraryPackagesAreProtected() {
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Pictures/Photos Library.photoslibrary/originals/a.heic")))
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Apps/Tool.app/Contents/Info.plist")))
        // The package itself can be renamed or moved to the Trash like any file.
        XCTAssertFalse(defaults.isProtected(url("/Users/test/Pictures/Photos Library.photoslibrary")))
    }

    func testMostSpecificRuleWins() {
        let paths = ProtectedPaths(rules: [
            PathRule(path: "~/Work", kind: .deny),
            PathRule(path: "~/Work/Scratch", kind: .allow),
            PathRule(path: "~/Work/Scratch/Keep", kind: .deny),
        ], home: home)
        XCTAssertTrue(paths.isProtected(url("/Users/test/Work/a")))
        XCTAssertFalse(paths.isProtected(url("/Users/test/Work/Scratch/a")))
        XCTAssertTrue(paths.isProtected(url("/Users/test/Work/Scratch/Keep/a")))
        XCTAssertEqual(paths.protection(for: url("/Users/test/Work/Scratch/Keep/a"))?.path, "~/Work/Scratch/Keep")
    }

    func testPrivateAliasesAreResolved() {
        // /var and /tmp are symlinks into /private.
        XCTAssertTrue(defaults.isProtected(url("/var/log/system.log")))
    }

    func testRulePathsAreCanonicalizedToo() {
        // A rule typed as /var/... must match the real /private/var/... path, and the other way round.
        let viaAlias = ProtectedPaths(rules: [PathRule(path: "/var/db", kind: .deny)], home: home)
        XCTAssertTrue(viaAlias.isProtected(url("/private/var/db/x")))
        XCTAssertTrue(viaAlias.isProtected(url("/var/db/x")))
    }

    func testSymlinkIsJudgedByWhereItIsNotWhereItPoints() throws {
        let temp = TempDir()
        defer { temp.remove() }
        let guarded = temp.dir("Guarded")
        let open = temp.dir("Open")
        let paths = ProtectedPaths(rules: [PathRule(path: guarded.path, kind: .deny)], home: home)
        // A link inside the protected folder that points outside it is protected…
        let inside = guarded.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: inside, withDestinationURL: open)
        XCTAssertTrue(paths.isProtected(inside))
        // …and a link outside that points into it is not.
        let outside = open.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: outside, withDestinationURL: guarded)
        XCTAssertFalse(paths.isProtected(outside))
    }

    func testFindsProtectedFoldersInsideAFolder() {
        let paths = ProtectedPaths(rules: [
            PathRule(path: "~/Documents/Finance/Taxes", kind: .deny),
            PathRule(path: "~/Documents/Open", kind: .allow),
        ], home: home)
        XCTAssertEqual(paths.protectedDescendant(of: url("/Users/test/Documents/Finance"))?.path,
                       "~/Documents/Finance/Taxes")
        XCTAssertNil(paths.protectedDescendant(of: url("/Users/test/Documents/Open")))
        XCTAssertNil(paths.protectedDescendant(of: url("/Users/test/Documents/Finance/Taxes/2024")))
    }

    func testNoRulesProtectsNothingButPackageContents() {
        let none = ProtectedPaths(rules: [], home: home)
        XCTAssertFalse(none.isProtected(url("/System/x")))
        XCTAssertTrue(none.isProtected(url("/x/Photos.photoslibrary/database/a")))
    }

    func testRuleRoundTripsThroughJSON() throws {
        let rules = ProtectedPaths.defaultRules()
        let decoded = try JSONDecoder().decode([PathRule].self, from: JSONEncoder().encode(rules))
        XCTAssertEqual(decoded, rules)
    }
}
