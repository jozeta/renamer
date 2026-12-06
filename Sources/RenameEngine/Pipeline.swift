import Foundation
import FileCore

/// The order items are numbered in.
public enum SortKey: String, Codable, Sendable, CaseIterable {
    /// Like Finder: "file2" before "file10".
    case naturalName
    case name, created, modified, size, exifDate
    /// The order the files were added in.
    case added
}

/// An ordered list of steps plus the order used for numbering.
public struct Pipeline: Codable, Sendable, Equatable {
    public var steps: [RenameStep]
    public var sort: SortKey
    public var ascending: Bool

    /// Steps are looked up by id, so a repeated id (from edited or damaged settings) gets a new one; the
    /// first keeps its own.
    public func withUniqueIDs() -> Pipeline {
        var seen = Set<UUID>()
        var unique = self
        for index in unique.steps.indices where !seen.insert(unique.steps[index].id).inserted {
            unique.steps[index].id = UUID()
        }
        return unique
    }

    public init(steps: [RenameStep] = [], sort: SortKey = .naturalName, ascending: Bool = true) {
        self.steps = steps
        self.sort = sort
        self.ascending = ascending
    }

    /// The same steps in the same order and the same numbering order, whatever the steps' ids.
    public func hasSameSteps(as other: Pipeline) -> Bool {
        sort == other.sort && ascending == other.ascending && steps.count == other.steps.count
            && zip(steps, other.steps).allSatisfy { lhs, rhs in
                lhs.kind == rhs.kind && lhs.target == rhs.target && lhs.isEnabled == rhs.isEnabled
            }
    }
}

public enum RenameStatus: Sendable, Equatable {
    case unchanged
    case ok
    case error(String)
}

/// What one item would be renamed to, and whether that is possible.
public struct RenameProposal: Sendable, Identifiable, Equatable {
    public var id: URL { item.id }
    public let item: FileItem
    public let newName: String
    public var status: RenameStatus
    public var warnings: [String]

    public init(item: FileItem, newName: String, status: RenameStatus, warnings: [String] = []) {
        self.item = item
        self.newName = newName
        self.status = status
        self.warnings = warnings
    }

    public var isChange: Bool { status == .ok }
}

public extension RenameStep {
    /// Added but not filled in yet (a regex without a pattern): skipped instead of failing every row.
    var isIncomplete: Bool {
        switch kind {
        case let .regex(options), let .regexExtract(options): options.pattern.isEmpty
        default: false
        }
    }
}

public enum PipelineEngine {
    /// Runs the pipeline over the items. Pure apart from reading image metadata through the context.
    /// The result has one proposal per item, in the input order.
    public static func apply(_ pipeline: Pipeline, to items: [FileItem], context: RenameContext) -> [RenameProposal] {
        let pipeline = pipeline.withUniqueIDs()
        let steps = pipeline.steps.filter { $0.isEnabled && !$0.isIncomplete }

        // A step that can't run (bad regex, bad template) stops the whole preview with its message.
        if let problem = firstProblem(in: steps, all: pipeline.steps) {
            return items.map { RenameProposal(item: $0, newName: $0.name, status: .error(problem)) }
        }
        let (globalIndex, folderIndex) = positions(of: items, pipeline: pipeline, context: context)
        let run = Run(steps: steps, numbers: Dictionary(uniqueKeysWithValues: pipeline.steps.enumerated().map { ($1.id, $0 + 1) }),
                      templates: parsedTemplates(steps), regexes: preparedRegexes(steps), context: context)

        var proposals: [RenameProposal] = []
        proposals.reserveCapacity(items.count)
        for index in items.indices {
            // A newer preview replaces this one (its result is thrown away).
            if Task.isCancelled { return stopped(items, "Cancelled") }
            do throws(StepStop) {
                proposals.append(try run.propose(items[index], counter: globalIndex[index] + 1, folderIndex: folderIndex[index]))
            } catch {
                // A regex that ran too long on one name stops the whole preview, like a step that can't run.
                return stopped(items, Task.isCancelled ? "Cancelled" : error.message)
            }
        }
        return proposals
    }

    private static func stopped(_ items: [FileItem], _ message: String) -> [RenameProposal] {
        items.map { RenameProposal(item: $0, newName: $0.name, status: .error(message)) }
    }

    /// Why a step stopped the whole preview, in words for the user.
    private struct StepStop: Error { let message: String }

    /// What every file's run through the steps shares.
    private struct Run {
        let steps: [RenameStep]
        /// Each step's number as the user sees it (counting disabled steps).
        let numbers: [UUID: Int]
        let templates: [UUID: Template]
        let regexes: [UUID: RegexStep.Prepared]
        let context: RenameContext

        func propose(_ item: FileItem, counter: Int, folderIndex: Int) throws(StepStop) -> RenameProposal {
            var warnings: [String] = []
            var parts = item.isDirectory ? NameParts(stem: item.name, ext: "") : item.nameParts(context.extensionPolicy)
            for step in steps {
                if case let .changeExtension(ext) = step.kind {
                    // The extension whatever the target; folders keep their names.
                    if !item.isDirectory { parts = NameParts(stem: parts.stem, ext: ChangeExtension.cleaned(ext)) }
                    continue
                }
                let current: String = switch step.target {
                case .name: parts.stem
                case .ext: parts.ext
                case .filename: parts.filename
                }
                let input = StepInput(values: TokenValues(item: item, stem: parts.stem, counter: counter),
                                      templates: templates, regexes: regexes, context: context,
                                      numberIndex: { $0.resetPerFolder ? folderIndex : counter - 1 },
                                      stepNumber: numbers[step.id] ?? 0)
                let changed: String
                do throws(RegexError) {
                    changed = try PipelineEngine.run(step, on: current, input, warnings: &warnings)
                } catch {
                    throw StepStop(message: "Step \(numbers[step.id] ?? 0), on “\(item.name)”: \(error.message)")
                }
                switch step.target {
                case .name: parts = NameParts(stem: changed, ext: parts.ext)
                case .ext: parts = NameParts(stem: parts.stem, ext: changed)
                case .filename:
                    parts = item.isDirectory ? NameParts(stem: changed, ext: "")
                        : NameParts.split(changed, policy: context.extensionPolicy)
                }
            }
            let newName = parts.filename
            let unchanged = Array(newName.unicodeScalars) == Array(item.name.unicodeScalars)
            return RenameProposal(item: item, newName: newName, status: unchanged ? .unchanged : .ok,
                                  warnings: Array(Set(warnings)).sorted())
        }
    }

    // MARK: Steps

    /// What a step needs besides its own settings and the text.
    private struct StepInput {
        let values: TokenValues
        let templates: [UUID: Template]
        let regexes: [UUID: RegexStep.Prepared]
        let context: RenameContext
        let numberIndex: (NumberOptions) -> Int
        /// The step's number in the pipeline: random values depend on where a step is, not on its id
        /// (applying a preset gives its steps new ids).
        let stepNumber: Int

        /// Random values for this file and step: the same for the same session seed.
        func random() -> StableRandom {
            StableRandom(seed: context.seed, mixing: [values.item.url.path, String(stepNumber)])
        }
    }

    private static func run(_ step: RenameStep, on text: String, _ input: StepInput,
                            warnings: inout [String]) throws(RegexError) -> String {
        let (values, templates, context, numberIndex) = (input.values, input.templates, input.context, input.numberIndex)
        switch step.kind {
        case let .insert(_, position):
            guard let template = templates[step.id] else { return text }
            let rendered = template.render(values, context)
            warnings += rendered.warnings
            return TextOperations.apply(.insert(text: rendered.text, at: position), to: text)
        case .template:
            guard let template = templates[step.id] else { return text }
            let rendered = template.render(values, context)
            warnings += rendered.warnings
            return rendered.text
        case .regex:
            return try input.regexes[step.id]?.replace(text) ?? text
        case .regexExtract:
            return try input.regexes[step.id]?.extract(text) ?? text
        case let .changeCase(style):
            return TextOperations.changeCase(text, style, random: input.random())
        case let .insertValue(value, position, separator):
            let item = values.item
            let rendered = value.render(item, context, random: input.random())
            guard let inserted = rendered.text else {
                warnings.append("No \(rendered.missing ?? "value") for “\(item.name)”.")
                return text
            }
            return InsertValue.insert(inserted, separator: separator, at: position, in: text)
        case let .renumber(options):
            let result = Renumber.apply(options, to: text)
            if let warning = result.warning { warnings.append(warning) }
            return result.text
        case let .number(options):
            let rendered = options.render(at: numberIndex(options))
            if let warning = rendered.warning { warnings.append(warning) }
            let number = rendered.text
            return options.position == .prefix ? number + options.separator + text : text + options.separator + number
        default:
            return TextOperations.apply(step.kind, to: text)
        }
    }

    /// Every regex step compiled once (firstProblem has already refused any that don't compile).
    private static func preparedRegexes(_ steps: [RenameStep]) -> [UUID: RegexStep.Prepared] {
        var prepared: [UUID: RegexStep.Prepared] = [:]
        for step in steps {
            switch step.kind {
            case let .regex(options), let .regexExtract(options): prepared[step.id] = try? RegexStep.Prepared(options)
            default: continue
            }
        }
        return prepared
    }

    private static func firstProblem(in enabled: [RenameStep], all: [RenameStep]) -> String? {
        for step in enabled {
            let position = (all.firstIndex { $0.id == step.id } ?? 0) + 1
            switch step.kind {
            case let .regex(options), let .regexExtract(options):
                if let error = RegexStep.validate(options) { return "Step \(position): \(error.message)" }
            case let .template(text), let .insert(text, _):
                do throws(TemplateError) {
                    _ = try Template(parsing: text)
                } catch {
                    return "Step \(position): \(error.message)"
                }
            case let .insertValue(.date(_, format), _, _):
                if let problem = Template.dateFormatProblem(format) { return "Step \(position): \(problem)" }
            default:
                continue
            }
        }
        return nil
    }

    private static func parsedTemplates(_ steps: [RenameStep]) -> [UUID: Template] {
        var templates: [UUID: Template] = [:]
        for step in steps {
            switch step.kind {
            case let .template(text), let .insert(text, _):
                templates[step.id] = try? Template(parsing: text)
            default:
                continue
            }
        }
        return templates
    }

    // MARK: Ordering

    /// For each item (by input index): its 0-based position in the sort order, overall and within its folder.
    private static func positions(of items: [FileItem], pipeline: Pipeline,
                                  context: RenameContext) -> (global: [Int], folder: [Int]) {
        let exifDates: [Date?] = pipeline.sort == .exifDate
            ? items.map { $0.isCloudPlaceholder ? nil : context.imageMetadata($0.url)?.captureDate } : []
        let order = items.indices.sorted { lhs, rhs in
            let result = compare(items[lhs], items[rhs], key: pipeline.sort, ascending: pipeline.ascending,
                                 exif: exifDates.isEmpty ? nil : (exifDates[lhs], exifDates[rhs]))
            if result == .orderedSame { return pipeline.ascending || pipeline.sort != .added ? lhs < rhs : lhs > rhs }
            return result == .orderedAscending
        }
        var global = Array(repeating: 0, count: items.count)
        var folder = Array(repeating: 0, count: items.count)
        var perFolder: [URL: Int] = [:]
        for (position, index) in order.enumerated() {
            global[index] = position
            let parent = items[index].url.deletingLastPathComponent()
            folder[index] = perFolder[parent, default: 0]
            perFolder[parent, default: 0] += 1
        }
        return (global, folder)
    }

    /// The order of two items in the final sort, direction included. For `.added` it is
    /// `.orderedSame`, so the caller's tie-break by input position decides (reversed when descending).
    private static func compare(_ lhs: FileItem, _ rhs: FileItem, key: SortKey, ascending: Bool,
                                exif: (Date?, Date?)?) -> ComparisonResult {
        func directed(_ result: ComparisonResult) -> ComparisonResult {
            guard !ascending else { return result }
            switch result {
            case .orderedAscending: return .orderedDescending
            case .orderedDescending: return .orderedAscending
            case .orderedSame: return .orderedSame
            }
        }
        switch key {
        case .naturalName: return directed(lhs.name.localizedStandardCompare(rhs.name))
        case .name: return directed(lhs.name.compare(rhs.name))
        case .created: return compareDates(lhs.created, rhs.created, directed)
        case .modified: return compareDates(lhs.modified, rhs.modified, directed)
        case .size:
            return directed(lhs.size == rhs.size ? .orderedSame : (lhs.size < rhs.size ? .orderedAscending : .orderedDescending))
        case .exifDate: return compareDates(exif?.0, exif?.1, directed)
        case .added: return .orderedSame
        }
    }

    /// Missing dates sort last whatever the direction.
    private static func compareDates(_ lhs: Date?, _ rhs: Date?,
                                     _ directed: (ComparisonResult) -> ComparisonResult) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (lhs?, rhs?): directed(lhs.compare(rhs))
        case (nil, nil): .orderedSame
        case (nil, _): .orderedDescending
        case (_, nil): .orderedAscending
        }
    }
}
