import Foundation
import FileCore
import DuplicateEngine

/// What the compare sheet shows: which files, and their details side by side.
enum CompareDetails {
    static let maximumFiles = 4

    /// One detail across the compared files. Values are plain text from the file (never interpreted).
    struct Row: Identifiable, Equatable {
        let id: String
        let values: [String]
        var differs: Bool { Set(values).count > 1 }
    }

    /// Size, dimensions, dates, camera and folder. Image rows appear only when a file has them;
    /// a missing value is "—".
    static func rows(_ files: [FileItem], metadata: [URL: ImageMetadata?]) -> [Row] {
        let details = files.map { metadata[$0.url] ?? nil }
        func text(_ value: String?) -> String { value.flatMap { $0.isEmpty ? nil : $0 } ?? "—" }
        func date(_ value: Date?) -> String { value.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "—" }
        func imageRow(_ label: String, _ value: (ImageMetadata) -> String?) -> Row? {
            let values = details.map { $0.flatMap(value) }
            return values.allSatisfy { $0 == nil } ? nil : Row(id: label, values: values.map(text))
        }
        let rows: [Row?] = [
            Row(id: "Size", values: files.map { ByteCountFormatter.string(fromByteCount: $0.size, countStyle: .file) }),
            imageRow("Dimensions") { meta in
                guard let width = meta.pixelWidth, let height = meta.pixelHeight else { return nil }
                return "\(width) × \(height)"
            },
            Row(id: "Created", values: files.map { date($0.created) }),
            Row(id: "Modified", values: files.map { date($0.modified) }),
            imageRow("Captured") { $0.captureDate.map { date($0) } },
            imageRow("Camera") { meta in
                let parts = [meta.cameraMake, meta.cameraModel].compactMap { $0 }.filter { !$0.isEmpty }
                return parts.isEmpty ? nil : parts.joined(separator: " ")
            },
            Row(id: "Folder", values: files.map { $0.url.deletingLastPathComponent().path }),
        ]
        return rows.compactMap { $0 }
    }

    /// The files to compare: the selected rows when 2–4 are selected (in group order), otherwise the
    /// first four with the kept file first.
    static func files(for group: DuplicateGroup, selected: Set<URL>, keeper: URL?) -> [FileItem] {
        let chosen = group.files.filter { selected.contains($0.url) }
        if (2...maximumFiles).contains(chosen.count) { return chosen }
        let kept = group.files.filter { $0.url == keeper }
        return Array((kept + group.files.filter { $0.url != keeper }).prefix(maximumFiles))
    }
}
