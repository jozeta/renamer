import Foundation
import FileCore

/// Duplicate groups as a CSV or JSON file: every group with its score and explanation, and every
/// file with its details, whether the rules keep it and whether it is chosen for removal.
public struct DuplicateReport: Sendable {
    public let groups: [DuplicateGroup]
    public let chosen: Set<URL>
    /// The file the rules keep, per group id.
    public let keepers: [UUID: URL]
    public let created: Date

    public init(groups: [DuplicateGroup], chosen: Set<URL>, keepers: [UUID: URL], created: Date = Date()) {
        self.groups = groups
        self.chosen = chosen
        self.keepers = keepers
        self.created = created
    }

    // MARK: CSV

    /// RFC 4180 with CRLF line ends and a byte order mark, so spreadsheets read UTF-8 names right.
    /// Every text cell is quoted, and one starting with = + - @ tab or CR gets a leading ' so a
    /// spreadsheet shows it as text instead of running it as a formula (file names are untrusted).
    public func csv() -> String {
        var lines = ["group,kind,score,explanation,path,name,size,modified,created,hash,keep,chosen"]
        for (index, group) in groups.enumerated() {
            let explanation = group.evidence.map(\.observed).joined(separator: "; ")
            for file in group.files {
                lines.append([
                    String(index + 1), Self.text(group.kind.title), String(group.score), Self.text(explanation),
                    Self.text(file.url.path), Self.text(file.name), String(file.size),
                    Self.text(file.modified.map(Self.date) ?? ""), Self.text(file.created.map(Self.date) ?? ""),
                    Self.text(group.hash ?? ""), keepers[group.id] == file.url ? "yes" : "",
                    chosen.contains(file.url) ? "yes" : "",
                ].joined(separator: ","))
            }
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    static func text(_ value: String) -> String {
        var safe = value
        if let first = safe.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) { safe = "'" + safe }
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func date(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: JSON

    private struct File: Encodable {
        let format = "renamer-duplicates"
        let version = 1
        let created: Date
        let groups: [Group]
    }

    private struct Group: Encodable {
        let number: Int
        let kind: String
        let title: String
        let score: Int
        let evidence: [Point]
        let hash: String?
        let files: [Entry]
    }

    private struct Point: Encodable {
        let criterion: String
        let observed: String
        let points: Int
    }

    private struct Entry: Encodable {
        let path: String
        let name: String
        let size: Int64
        let modified: Date?
        let created: Date?
        let keep: Bool
        let chosen: Bool
    }

    /// Names as they are (JSON quotes everything), dates in ISO 8601.
    public func json() -> Data {
        let file = File(created: created, groups: groups.enumerated().map { index, group in
            Group(number: index + 1, kind: group.kind.rawValue, title: group.kind.title, score: group.score,
                  evidence: group.evidence.map { Point(criterion: $0.criterion, observed: $0.observed, points: $0.contribution) },
                  hash: group.hash,
                  files: group.files.map { file in
                      Entry(path: file.url.path, name: file.name, size: file.size, modified: file.modified, created: file.created,
                            keep: keepers[group.id] == file.url, chosen: chosen.contains(file.url))
                  })
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(file)) ?? Data()
    }
}
