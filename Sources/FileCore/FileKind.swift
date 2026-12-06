import Foundation
import UniformTypeIdentifiers

/// A broad kind of file, for filters and names. Decided by the content type the file system reports,
/// else by the extension; folders and unknown types are `.other`.
public enum FileKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case image, video, audio, document, archive, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .image: "Image"
        case .video: "Video"
        case .audio: "Audio"
        case .document: "Document"
        case .archive: "Archive"
        case .other: "Other"
        }
    }

    public static func of(_ item: FileItem) -> FileKind {
        guard !item.isDirectory else { return .other }
        if let type = item.contentType, let kind = kind(of: type) { return kind }
        let ext = (item.name as NSString).pathExtension.lowercased()
        if let kind = byExtension[ext] { return kind }
        return UTType(filenameExtension: ext).flatMap(kind(of:)) ?? .other
    }

    private static func kind(of type: UTType) -> FileKind? {
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .archive) || type.conforms(to: .diskImage) { return .archive }
        let documents: [UTType] = [.pdf, .text, .spreadsheet, .presentation, .rtf, .rtfd, .epub]
        if documents.contains(where: type.conforms(to:)) { return .document }
        return nil
    }

    /// Extensions macOS may not know (or reports as plain data).
    private static let byExtension: [String: FileKind] = [
        "docx": .document, "doc": .document, "xlsx": .document, "xls": .document, "pptx": .document,
        "ppt": .document, "pages": .document, "numbers": .document, "key": .document, "odt": .document,
        "ods": .document, "md": .document, "7z": .archive, "rar": .archive, "gz": .archive, "tgz": .archive,
        "bz2": .archive, "xz": .archive, "dmg": .archive, "iso": .archive, "flac": .audio, "opus": .audio,
        "mkv": .video, "webm": .video, "bin": .other,
    ]
}
