import XCTest
import UniformTypeIdentifiers
@testable import FileCore

final class FileKindTests: XCTestCase {
    private func item(_ name: String, type: UTType? = nil, isDirectory: Bool = false) -> FileItem {
        let url = URL(fileURLWithPath: "/x/\(name)")
        return FileItem(url: url, name: name, parentName: "x", isDirectory: isDirectory, isPackage: false, isSymlink: false,
                        isHidden: false, size: 1, created: nil, modified: nil, accessed: nil, contentType: type, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    func testKindsFromTheExtension() {
        let cases: [(String, FileKind)] = [
            ("a.jpg", .image), ("a.HEIC", .image), ("a.png", .image), ("a.svg", .image),
            ("a.mov", .video), ("a.mp4", .video), ("a.mp3", .audio), ("a.m4a", .audio), ("a.flac", .audio),
            ("a.pdf", .document), ("a.txt", .document), ("a.docx", .document), ("a.xlsx", .document),
            ("a.pages", .document), ("a.md", .document),
            ("a.zip", .archive), ("a.tar.gz", .archive), ("a.dmg", .archive), ("a.7z", .archive),
            ("a.bin", .other), ("no extension", .other),
        ]
        for (name, kind) in cases { XCTAssertEqual(FileKind.of(item(name)), kind, name) }
    }

    func testTheContentTypeComesFirst() {
        XCTAssertEqual(FileKind.of(item("photo.bin", type: .jpeg)), .image)
        XCTAssertEqual(FileKind.of(item("Folder", isDirectory: true)), .other)
    }

    func testLabels() {
        XCTAssertEqual(FileKind.allCases.map(\.label), ["Image", "Video", "Audio", "Document", "Archive", "Other"])
    }
}
