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

    func testLightroomAndCaptureOneCataloguesAreSealed() {
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Pictures/Lightroom/Catalog.lrlibrary/x.jpg")))
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Pictures/Lightroom/Catalog Previews.lrdata/a/b.lrprev")))
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Pictures/Shoot.cosessiondb/Cache/1.jpg")))
        XCTAssertTrue(defaults.isProtected(url("/Users/test/Pictures/Main.cocatalog/Originals/2.jpg")))
        // The catalogue file itself is an ordinary file.
        XCTAssertFalse(defaults.isProtected(url("/Users/test/Pictures/Lightroom/Catalog.lrcat")))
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

    /// A batch resolves each folder once and checks names in it; the answer is the same as one by one.
    func testCheckingANameInAResolvedFolderMatchesCheckingTheItem() throws {
        let temp = TempDir()
        defer { temp.remove() }
        let guarded = temp.dir("Guarded")
        let linked = temp.url.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: guarded)
        let paths = ProtectedPaths(rules: ProtectedPaths.defaultRules() + [PathRule(path: guarded.path, kind: .deny)], home: home)
        let items = [
            guarded.appendingPathComponent("a.txt"), linked.appendingPathComponent("a.txt"),
            temp.url.appendingPathComponent("free.txt"), url("/Users/test/Pictures/x.photoslibrary/inside.jpg"),
            url("/Users/test/Library/Mobile Documents/doc.txt"), url("/Users/test/Library/prefs.plist"),
            url("/var/folders/x.txt"), url("/Users/test/Desktop/./b/../c.txt"), url("/top.txt"),
        ]
        for item in items {
            let folder = ProtectedPaths.resolvedFolder(of: item)
            XCTAssertEqual(paths.protection(forName: item.lastPathComponent, inResolvedFolder: folder),
                           paths.protection(for: item), item.path)
        }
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
