import Foundation
import FileCore

/// Which of a file's dates the Insert Date step uses.
public enum DateSource: String, Codable, Sendable, CaseIterable {
    case created, modified, exifTaken, now

    public var label: String {
        switch self {
        case .created: "date created"
        case .modified: "date modified"
        case .exifTaken: "date taken (EXIF)"
        case .now: "today's date"
        }
    }
}

/// The characters a random value is made of.
public enum RandomCharacters: String, Codable, Sendable, CaseIterable {
    case digits, letters, alphanumeric

    public var label: String {
        switch self {
        case .digits: "digits"
        case .letters: "letters"
        case .alphanumeric: "letters and digits"
        }
    }

    var pool: [Character] {
        switch self {
        case .digits: Array("0123456789")
        case .letters: Array("abcdefghijklmnopqrstuvwxyz")
        case .alphanumeric: Array("abcdefghijklmnopqrstuvwxyz0123456789")
        }
    }
}

/// A detail of the file the Insert File Info step uses.
public enum FileInfo: String, Codable, Sendable, CaseIterable {
    case size, dimensions, cameraModel, kind

    public var label: String {
        switch self {
        case .size: "size"
        case .dimensions: "image size"
        case .cameraModel: "camera model"
        case .kind: "kind"
        }
    }
}

/// The characters the Remove by Kind step removes.
public enum CharacterKind: String, Codable, Sendable, CaseIterable {
    case digits, punctuation, symbols, emoji, whitespace
    /// Everything but letters, digits and spaces.
    case allButLettersDigitsSpaces

    public var label: String {
        switch self {
        case .digits: "digits"
        case .punctuation: "punctuation"
        case .symbols: "symbols"
        case .emoji: "emoji"
        case .whitespace: "spaces"
        case .allButLettersDigitsSpaces: "all but letters, digits and spaces"
        }
    }

    func matches(_ character: Character) -> Bool {
        switch self {
        case .digits: character.isNumber
        case .punctuation: character.isPunctuation
        case .symbols: character.isSymbol
        case .emoji: Self.isEmoji(character)
        case .whitespace: character.isWhitespace
        case .allButLettersDigitsSpaces: !(character.isLetter || character.isNumber || character == " ")
        }
    }

    private static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1)
    }
}

/// What an Insert step inserts.
public enum InsertValue: Codable, Sendable, Equatable {
    case date(DateSource, format: String)
    /// The names of the last `levels` folders above the file, outermost first.
    case folders(levels: Int, separator: String)
    case random(RandomCharacters, length: Int)
    /// A version 4 UUID; short is its first 8 hexadecimal digits.
    case guid(short: Bool, uppercase: Bool)
    case info(FileInfo)

    var summary: String {
        switch self {
        case let .date(source, format): "\(source.label) (\(format))"
        case let .folders(levels, _): levels == 1 ? "folder name" : "\(levels) folder names"
        case let .random(characters, length): "\(length) random \(characters.label)"
        case let .guid(short, _): short ? "short GUID" : "GUID"
        case let .info(info): info.label
        }
    }

    /// The value for one file, or why there is none (a missing date or image detail).
    func render(_ item: FileItem, _ context: RenameContext, random: StableRandom) -> (text: String?, missing: String?) {
        var random = random
        switch self {
        case let .date(source, format):
            let date: Date? = switch source {
            case .created: item.created
            case .modified: item.modified
            case .exifTaken: metadata(item, context)?.captureDate
            case .now: context.now
            }
            guard let date else { return (nil, source == .exifTaken ? "EXIF date" : source.label) }
            return (Self.format(date, format, context), nil)
        case let .folders(levels, separator):
            // URL decomposes names (NFD): the nearest folder is its stored name, the ones above are
            // precomposed, as Finder and most apps store them.
            let above = item.url.deletingLastPathComponent().deletingLastPathComponent().pathComponents
                .filter { $0 != "/" }.map(\.precomposedStringWithCanonicalMapping)
            let folders = (above + [item.parentName]).filter { !$0.isEmpty }
            let count = min(max(levels, StepLimits.folderLevels.lowerBound), StepLimits.folderLevels.upperBound)
            guard item.url.deletingLastPathComponent().path != "/", !folders.isEmpty else { return (nil, "folder name") }
            return (folders.suffix(count).joined(separator: separator), nil)
        case let .random(characters, length):
            let pool = characters.pool
            let count = min(max(length, StepLimits.randomLength.lowerBound), StepLimits.randomLength.upperBound)
            return (String((0..<count).map { _ in pool[random.next(below: pool.count)] }), nil)
        case let .guid(short, uppercase):
            var bytes = (0..<16).map { _ in UInt8(truncatingIfNeeded: random.next()) }
            bytes[6] = bytes[6] & 0x0F | 0x40 // version 4
            bytes[8] = bytes[8] & 0x3F | 0x80 // RFC 4122 variant
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            let groups = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { range in
                String(hex.dropFirst(range.lowerBound).prefix(range.count))
            }
            let guid = short ? groups[0] : groups.joined(separator: "-")
            return (uppercase ? guid.uppercased() : guid, nil)
        case let .info(info):
            switch info {
            case .size: return (FileSize.text(item.size), nil)
            case .kind: return (FileKind.of(item).label, nil)
            case .dimensions:
                guard let image = metadata(item, context), let width = image.pixelWidth, let height = image.pixelHeight else {
                    return (nil, "image size")
                }
                return ("\(width)x\(height)", nil)
            case .cameraModel:
                guard let model = metadata(item, context)?.cameraModel else { return (nil, "camera model") }
                return (model, nil)
            }
        }
    }

    private func metadata(_ item: FileItem, _ context: RenameContext) -> ImageMetadata? {
        item.isCloudPlaceholder || item.isDirectory ? nil : context.imageMetadata(item.url)
    }

    private static func format(_ date: Date, _ format: String, _ context: RenameContext) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// Joins the value to the text with `separator` on the side that faces the text.
    static func insert(_ value: String, separator: String, at position: InsertPosition, in text: String) -> String {
        if case let .afterText(anchor) = position, anchor.isEmpty || !text.contains(anchor) { return text }
        if case let .beforeText(anchor) = position, anchor.isEmpty || !text.contains(anchor) { return text }
        guard !text.isEmpty else { return value }
        var position = position
        if case let .index(index) = position, index >= text.count { position = .end }
        let piece: String = switch position {
        case .end, .afterText: separator + value
        case .start, .index, .beforeText: value + separator
        }
        return TextOperations.apply(.insert(text: piece, at: position), to: text)
    }
}

/// A file size in decimal units, as Finder shows it ("3.2 MB"), the same in every language.
public enum FileSize {
    public static func text(_ bytes: Int64) -> String {
        guard bytes >= 1_000 else { return "\(bytes) B" }
        let units = ["KB", "MB", "GB", "TB", "PB"]
        var value = Double(bytes) / 1_000
        var unit = 0
        while value >= 999.95, unit < units.count - 1 {
            value /= 1_000
            unit += 1
        }
        let rounded = (value * 10).rounded() / 10
        let number = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        return "\(number) \(units[unit])"
    }
}

/// The Change Extension step's value as it goes into a name.
enum ChangeExtension {
    /// Without surrounding spaces or a leading dot.
    static func cleaned(_ ext: String) -> String {
        var cleaned = ext.trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        return cleaned
    }
}
