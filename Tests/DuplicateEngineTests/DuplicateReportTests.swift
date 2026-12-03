import XCTest
@testable import DuplicateEngine
@testable import FileCore

final class DuplicateReportTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14T22:13:20Z

    private func item(_ path: String, size: Int64 = 10) -> FileItem {
        let url = URL(fileURLWithPath: path)
        return FileItem(url: url, name: url.lastPathComponent, parentName: url.deletingLastPathComponent().lastPathComponent,
                        isDirectory: false, isPackage: false, isSymlink: false, isHidden: false, size: size,
                        created: date, modified: date, accessed: nil, contentType: nil, fileID: nil,
                        volumeID: nil, isReadable: true, isWritable: true, isCloudPlaceholder: false)
    }

    /// Names a spreadsheet must not run, and names CSV must quote.
    private lazy var tricky = [
        item("/x/=HYPERLINK(\"example.invalid\",\"y\").jpg"), // a name can't hold "/"
        item("/x/a, \"quoted\"\nline.jpg"),
        item("/x/+1.jpg"), item("/x/-2.jpg"), item("/x/@x.jpg"), item("/x/plain å.jpg"),
    ]

    private lazy var groups = [
        DuplicateGroup(kind: .identical, files: tricky, score: 100,
                       evidence: [Evidence(criterion: "Content", observed: "Same SHA-256 hash", contribution: 100)], hash: "abc123"),
        DuplicateGroup(kind: .likelyRelated, files: [item("/y/report.txt", size: 29), item("/y/report (1).txt", size: 30)], score: 85,
                       evidence: [Evidence(criterion: "Name", observed: "same name", contribution: 60),
                                  Evidence(criterion: "Size", observed: "similar size", contribution: 25)]),
    ]

    private func report() -> DuplicateReport {
        DuplicateReport(groups: groups, chosen: [tricky[1].url, tricky[2].url], keepers: [groups[0].id: tricky[5].url], created: date)
    }

    /// RFC 4180: fields separated by commas, quoted fields may hold commas, newlines and "" for a quote.
    private func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let characters = Array(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            index += 1
            if quoted {
                guard character == "\"" else { field.append(character); continue }
                if index < characters.count, characters[index] == "\"" {
                    field.append("\"") // "" inside quotes
                    index += 1
                } else {
                    quoted = false
                }
                continue
            }
            switch character {
            case "\"": quoted = true
            case ",":
                row.append(field)
                field = ""
            case "\r\n", "\n":
                rows.append(row + [field])
                row = []
                field = ""
            default: field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty { rows.append(row + [field]) }
        return rows
    }

    func testCSVHasAHeaderAndOneRowPerFile() {
        let rows = parse(report().csv())
        XCTAssertEqual(rows.first, ["group", "kind", "score", "explanation", "path", "name", "size", "modified", "created",
                                    "hash", "keep", "chosen"])
        XCTAssertEqual(rows.count, 1 + 6 + 2)
        XCTAssertTrue(rows.dropFirst().allSatisfy { $0.count == 12 })
    }

    func testNamesWithCommasQuotesAndNewlinesComeBackIntact() {
        let rows = parse(report().csv())
        XCTAssertTrue(rows.contains { $0[5] == "a, \"quoted\"\nline.jpg" })
        XCTAssertTrue(rows.contains { $0[5] == "plain å.jpg" })
    }

    func testCellsASpreadsheetWouldRunAreMadeText() {
        let names = parse(report().csv()).dropFirst().map { $0[5] }
        XCTAssertTrue(names.contains("'=HYPERLINK(\"example.invalid\",\"y\").jpg"))
        XCTAssertTrue(names.contains("'+1.jpg"))
        XCTAssertTrue(names.contains("'-2.jpg"))
        XCTAssertTrue(names.contains("'@x.jpg"))
        XCTAssertFalse(names.contains { $0.hasPrefix("=") || $0.hasPrefix("+") || $0.hasPrefix("-") || $0.hasPrefix("@") })
    }

    func testCSVSaysWhatIsKeptAndChosen() throws {
        let rows = parse(report().csv()).dropFirst()
        let kept = try XCTUnwrap(rows.first { $0[5] == "plain å.jpg" })
        XCTAssertEqual(kept[10], "yes")
        XCTAssertEqual(kept[11], "")
        XCTAssertEqual(rows.filter { $0[11] == "yes" }.count, 2)
        let related = try XCTUnwrap(rows.first { $0[5] == "report.txt" })
        XCTAssertEqual(Array(related[0...3]), ["2", "Likely related", "85", "same name; similar size"])
        XCTAssertEqual(related[7], "2023-11-14T22:13:20Z")
    }

    func testJSONHasEveryGroupAndFile() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: report().json()) as? [String: Any])
        XCTAssertEqual(object["format"] as? String, "renamer-duplicates")
        XCTAssertEqual(object["version"] as? Int, 1)
        let groups = try XCTUnwrap(object["groups"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0]["kind"] as? String, "identical")
        XCTAssertEqual(groups[0]["hash"] as? String, "abc123")
        let files = try XCTUnwrap(groups[0]["files"] as? [[String: Any]])
        XCTAssertEqual(files.count, 6)
        XCTAssertEqual(files.filter { $0["chosen"] as? Bool == true }.count, 2)
        XCTAssertTrue(files.contains { ($0["path"] as? String)?.hasPrefix("/x/=HYPERLINK") == true }, "JSON keeps names as they are")
        let evidence = try XCTUnwrap(groups[1]["evidence"] as? [[String: Any]])
        XCTAssertEqual(evidence.map { $0["points"] as? Int }, [60, 25])
    }
}
