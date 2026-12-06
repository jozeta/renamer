import Foundation
import FileCore

public enum TemplateError: Error, Equatable, Sendable {
    case unknownToken(String, position: Int)
    case unclosedBrace(position: Int)
    case badFormat(String, position: Int)

    public var message: String {
        switch self {
        case let .unknownToken(name, position):
            "Unknown token “{\(name)}” at position \(position + 1)."
        case let .unclosedBrace(position):
            "The “{” at position \(position + 1) is never closed. Use “{{” for a literal brace."
        case let .badFormat(format, position):
            "The format “\(format)” at position \(position + 1) can't be used: "
                + "dates can't contain “/” or “:”, and counters use zeros (000)."
        }
    }
}

/// A filename template such as `{created:yyyy-MM-dd}_{parent}_{counter:000}_{name}`.
/// Parsed once (so errors show while typing), rendered per file.
public struct Template: Sendable, Equatable {
    enum Segment: Sendable, Equatable {
        case literal(String)
        case token(Token, format: String?)
    }

    enum Token: String, Sendable, CaseIterable {
        case name, filename, ext, `extension`, parent, parentName = "parent.name", counter
        case date, time, now, created, modified, accessed
        case year, month, day, hour, minute, second
        case exifDate = "exif.date", exifCamera = "exif.camera", exifModel = "exif.model"

        var takesFormat: Bool {
            switch self {
            case .counter, .date, .time, .now, .created, .modified, .accessed, .exifDate: true
            default: false
            }
        }
    }

    let segments: [Segment]

    /// Every token name, for help text and autocompletion.
    public static var tokenNames: [String] { Token.allCases.map(\.rawValue) }

    public init(parsing text: String) throws(TemplateError) {
        var segments: [Segment] = []
        var literal = ""
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "{" && index + 1 < characters.count && characters[index + 1] == "{" {
                literal.append("{"); index += 2; continue
            }
            if character == "}" && index + 1 < characters.count && characters[index + 1] == "}" {
                literal.append("}"); index += 2; continue
            }
            guard character == "{" else { literal.append(character); index += 1; continue }

            guard let close = characters[index...].firstIndex(of: "}") else { throw .unclosedBrace(position: index) }
            let body = String(characters[(index + 1)..<close])
            let (name, format) = Self.split(body)
            guard let token = Token(rawValue: name.lowercased()) else { throw .unknownToken(name, position: index) }
            if let format {
                guard token.takesFormat, Self.isValid(format, for: token) else { throw .badFormat(format, position: index) }
            }
            if !literal.isEmpty { segments.append(.literal(literal)); literal = "" }
            segments.append(.token(token, format: format))
            index = close + 1
        }
        if !literal.isEmpty { segments.append(.literal(literal)) }
        self.segments = segments
    }

    /// The text for one item, plus warnings for values that were missing (rendered as empty).
    public func render(_ values: TokenValues, _ context: RenameContext) -> (text: String, warnings: [String]) {
        var renderer = Renderer(values: values, context: context)
        let text = segments.map { segment in
            switch segment {
            case .literal(let text): text
            case let .token(token, format): renderer.value(token, format: format)
            }
        }.joined()
        return (text, renderer.warnings)
    }

    public var usesImageMetadata: Bool {
        segments.contains { if case .token(let token, _) = $0 { [.exifDate, .exifCamera, .exifModel].contains(token) } else { false } }
    }

    private static func split(_ body: String) -> (String, String?) {
        guard let colon = body.firstIndex(of: ":") else { return (body, nil) }
        return (String(body[..<colon]), String(body[body.index(after: colon)...]))
    }

    /// Why a date format can't be used in a name (empty, too long, or with “/” or “:”); nil when it can.
    public static func dateFormatProblem(_ format: String) -> String? {
        guard StepLimits.dateFormatLength.contains(format.count) else {
            return format.isEmpty ? "Choose a date format." : "The date format is too long."
        }
        guard !format.contains("/"), !format.contains(":") else {
            return "A date format can't contain “/” or “:”; they aren't allowed in names."
        }
        return nil
    }

    private static func isValid(_ format: String, for token: Token) -> Bool {
        if token == .counter { return !format.isEmpty && format.allSatisfy { $0 == "0" } }
        return !format.isEmpty && !format.contains("/") && !format.contains(":")
    }
}

/// Renders tokens for one item; reads image metadata at most once.
private struct Renderer {
    let values: TokenValues
    let context: RenameContext
    var warnings: [String] = []
    private var image: ImageMetadata??

    init(values: TokenValues, context: RenameContext) {
        self.values = values
        self.context = context
    }

    mutating func value(_ token: Template.Token, format: String?) -> String {
        let item = values.item
        switch token {
        case .name: return values.stem
        case .filename: return item.name
        case .ext, .extension: return item.isDirectory ? "" : item.nameParts(context.extensionPolicy).ext
        case .parent, .parentName: return item.parentName
        case .counter:
            let digits = format?.count ?? context.counterPadding
            let number = String(values.counter)
            return String(repeating: "0", count: max(0, digits - number.count)) + number
        case .date: return formatted(context.now, format ?? context.defaultDateFormat)
        case .time: return formatted(context.now, format ?? "HH-mm-ss")
        case .now: return formatted(context.now, format ?? context.defaultDateFormat)
        case .created: return date(item.created, format, missing: "creation date")
        case .modified: return date(item.modified, format, missing: "modification date")
        case .accessed: return date(item.accessed, format, missing: "access date")
        case .year: return date(item.created, "yyyy", missing: "creation date")
        case .month: return date(item.created, "MM", missing: "creation date")
        case .day: return date(item.created, "dd", missing: "creation date")
        case .hour: return date(item.created, "HH", missing: "creation date")
        case .minute: return date(item.created, "mm", missing: "creation date")
        case .second: return date(item.created, "ss", missing: "creation date")
        case .exifDate: return date(imageMetadata()?.captureDate, format, missing: "EXIF date")
        case .exifCamera: return text(imageMetadata()?.cameraMake, missing: "camera make")
        case .exifModel: return text(imageMetadata()?.cameraModel, missing: "camera model")
        }
    }

    private mutating func imageMetadata() -> ImageMetadata? {
        if let image { return image }
        let loaded = values.item.isCloudPlaceholder ? nil : context.imageMetadata(values.item.url)
        image = .some(loaded)
        return loaded
    }

    private mutating func date(_ date: Date?, _ format: String?, missing: String) -> String {
        guard let date else {
            warnings.append("No \(missing) for “\(values.item.name)”.")
            return ""
        }
        return formatted(date, format ?? context.defaultDateFormat)
    }

    private mutating func text(_ value: String?, missing: String) -> String {
        guard let value else {
            warnings.append("No \(missing) for “\(values.item.name)”.")
            return ""
        }
        return value
    }

    private func formatted(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
