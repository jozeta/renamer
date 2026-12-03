import Foundation

/// A fresh temporary directory for one test. Files are generated here; nothing outside is touched.
final class TempDir {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("renamer-tests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Creates a file (and its parent folders) holding `bytes` zero bytes.
    @discardableResult
    func file(_ path: String, bytes: Int = 0) -> URL {
        let fileURL = url.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: fileURL.path, contents: Data(count: bytes))
        return fileURL
    }

    @discardableResult
    func dir(_ path: String) -> URL {
        let dirURL = url.appendingPathComponent(path, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        return dirURL
    }

    /// Names in a folder exactly as the file system returns them.
    func names(in path: String = "") -> [String] {
        let dirURL = path.isEmpty ? url : url.appendingPathComponent(path)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dirURL.path)) ?? []).sorted()
    }

    func remove() {
        // Restore permissions a test may have taken away, so cleanup can't fail.
        if let enumerator = FileManager.default.enumerator(atPath: url.path) {
            for case let sub as String in enumerator {
                chmod(url.appendingPathComponent(sub).path, 0o755)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }
}
