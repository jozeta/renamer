import Foundation
@testable import FileCore

/// File items that exist only in memory, for steps that need nothing from disk.
enum FileItemFixtures {
    static func item(_ path: String, size: Int64 = 1, created: Date? = nil, modified: Date? = nil,
                     isDirectory: Bool = false, parentName: String? = nil) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent,
                        parentName: parentName ?? url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: isDirectory, isPackage: false, isSymlink: false, isHidden: false, size: size,
                        created: created, modified: modified, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }
}
