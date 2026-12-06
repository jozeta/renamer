import Foundation

/// A saved rename pipeline with a name.
public struct RenamePreset: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var pipeline: Pipeline

    public init(id: UUID = UUID(), name: String, pipeline: Pipeline) {
        self.id = id
        self.name = name
        self.pipeline = pipeline
    }
}

public enum PresetError: Error, Equatable, Sendable {
    case tooLarge
    case notAPreset
    case newerVersion
    case damaged
    case badName
    case tooManySteps
    case textTooLong
    /// A step (numbered from 1) that can't be used, and why.
    case badStep(Int, String)

    public var message: String {
        switch self {
        case .tooLarge: "The file is too large to be a preset (at most 1 MB)."
        case .notAPreset: "This file isn't a renamer preset."
        case .newerVersion: "This preset was made by a newer version of renamer."
        case .damaged: "The preset is damaged and can't be read."
        case .badName: "A preset needs a name of 1 to \(PresetCodec.maximumName) characters."
        case .tooManySteps: "A preset can have at most \(PresetCodec.maximumSteps) steps."
        case .textTooLong: "A text in the preset is longer than \(PresetCodec.maximumText) characters."
        case let .badStep(number, reason): "Step \(number): \(reason)"
        }
    }
}

/// Reads and writes preset files. Imported files are untrusted: decoding checks the size, the
/// format and version, every text's length, every number against the editor's ranges and every
/// regular expression before anything is used, and gives the preset and its steps new ids.
public enum PresetCodec {
    public static let format = "renamer-preset"
    public static let version = 1
    public static let maximumSize = 1_048_576
    public static let maximumSteps = 100
    public static let maximumText = 1_000
    public static let maximumName = 100

    private struct File: Codable {
        var format: String
        var version: Int
        var name: String
        var pipeline: Pipeline
    }

    private struct Header: Decodable {
        var format: String?
        var version: Int?
    }

    public static func encode(_ preset: RenamePreset) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Encoding plain value types can't fail.
        return (try? encoder.encode(File(format: format, version: version, name: preset.name, pipeline: preset.pipeline))) ?? Data()
    }

    public static func decode(_ data: Data) throws(PresetError) -> RenamePreset {
        guard data.count <= maximumSize else { throw .tooLarge }
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.format == format,
              let fileVersion = header.version, fileVersion >= 1 else { throw .notAPreset }
        guard fileVersion <= version else { throw .newerVersion }
        // Every string anywhere in the file, before decoding builds anything from them.
        guard let object = try? JSONSerialization.jsonObject(with: data) else { throw .damaged }
        guard strings(in: object).allSatisfy({ $0.count <= maximumText }) else { throw .textTooLong }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { throw .damaged }
        return try checked(file)
    }

    /// What is wrong with a preset (one stored earlier, say), by the same checks as an import.
    public static func problem(in preset: RenamePreset) -> PresetError? {
        do {
            _ = try decode(encode(preset))
            return nil
        } catch {
            return error
        }
    }

    /// The name without surrounding spaces, or nil when that is empty or longer than `maximumName`.
    public static func validName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...maximumName).contains(name.count) ? name : nil
    }

    /// The preset in `file` with new ids, once its name and every step are within the limits.
    private static func checked(_ file: File) throws(PresetError) -> RenamePreset {
        guard let name = validName(file.name) else { throw .badName }
        guard file.pipeline.steps.count <= maximumSteps else { throw .tooManySteps }
        for (index, step) in file.pipeline.steps.enumerated() {
            if let reason = problem(with: step) { throw .badStep(index + 1, reason) }
        }
        var pipeline = file.pipeline
        for index in pipeline.steps.indices { pipeline.steps[index].id = UUID() }
        return RenamePreset(name: name, pipeline: pipeline)
    }

    private static func strings(in value: Any) -> [String] {
        switch value {
        case let text as String: [text]
        case let array as [Any]: array.flatMap(strings)
        case let dictionary as [String: Any]: dictionary.keys.map { $0 } + dictionary.values.flatMap(strings)
        default: []
        }
    }

    private static func problem(with value: InsertValue) -> String? {
        switch value {
        case let .date(_, format): Template.dateFormatProblem(format)
        case let .folders(levels, _): StepLimits.folderLevels.contains(levels) ? nil : "the number of folders is out of range."
        case let .random(_, length): StepLimits.randomLength.contains(length) ? nil : "the random length is out of range."
        case .guid, .info: nil
        }
    }

    /// Why a step can't be used, with the step editor's limits (`StepLimits`); nil when it can.
    static func problem(with step: RenameStep) -> String? {
        if let problem = step.condition?.problem { return problem }
        switch step.kind {
        case let .removeRange(from, length):
            guard StepLimits.position.contains(from), StepLimits.length.contains(length) else {
                return "the characters to remove are out of range."
            }
        case let .removeFirst(length), let .removeLast(length):
            guard StepLimits.length.contains(length) else {
                return "the number of characters is out of range (\(StepLimits.length.lowerBound)–\(StepLimits.length.upperBound))."
            }
        case let .insert(_, position):
            if case let .index(index) = position, !StepLimits.position.contains(index) { return "the position is out of range." }
        case let .number(options):
            guard StepLimits.start.contains(options.start), StepLimits.increment.contains(options.increment),
                  StepLimits.padding.contains(options.padding), StepLimits.repeatEach.contains(options.repeatEach),
                  StepLimits.restartAfter.contains(options.restartAfter) else { return "the numbering is out of range." }
        case let .regex(options), let .regexExtract(options):
            if !options.pattern.isEmpty, let error = RegexStep.validate(options) { return error.message }
        case let .insertValue(value, position, _):
            if case let .index(index) = position, !StepLimits.position.contains(index) { return "the position is out of range." }
            return problem(with: value)
        case let .padNumbers(width):
            guard StepLimits.padding.contains(width) else { return "the number of digits is out of range." }
        case let .renumber(options):
            guard StepLimits.renumberBlock.contains(options.block), StepLimits.renumberAmount.contains(options.amount) else {
                return "the number to change is out of range."
            }
        case let .truncate(length):
            guard StepLimits.truncate.contains(length) else { return "the length is out of range." }
        default: break
        }
        return nil
    }
}
