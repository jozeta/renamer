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
    /// What happens when new names collide.
    public var collisions: CollisionPolicy = .report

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

    public init(steps: [RenameStep] = [], sort: SortKey = .naturalName, ascending: Bool = true,
                collisions: CollisionPolicy = .report) {
        self.steps = steps
        self.sort = sort
        self.ascending = ascending
        self.collisions = collisions
    }

    /// Keys missing from pipelines saved by an earlier version keep their defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        steps = try container.decode([RenameStep].self, forKey: .steps)
        sort = try container.decode(.sort, or: SortKey.naturalName)
        ascending = try container.decode(.ascending, or: true)
        collisions = try container.decode(.collisions, or: CollisionPolicy.report)
    }

    /// The same steps in the same order and the same numbering order, whatever the steps' ids.
    public func hasSameSteps(as other: Pipeline) -> Bool {
        sort == other.sort && ascending == other.ascending && collisions == other.collisions
            && steps.count == other.steps.count
            && zip(steps, other.steps).allSatisfy { lhs, rhs in
                lhs.kind == rhs.kind && lhs.target == rhs.target && lhs.isEnabled == rhs.isEnabled
                    && lhs.condition == rhs.condition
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
    /// Text added to the pipeline's name so it doesn't collide (" (2)"), when the policy adds one.
    public var distinguisher: String?

    public init(item: FileItem, newName: String, status: RenameStatus, warnings: [String] = [],
                distinguisher: String? = nil) {
        self.item = item
        self.newName = newName
        self.status = status
        self.warnings = warnings
        self.distinguisher = distinguisher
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
        let order = sortOrder(of: items, pipeline: pipeline, context: context)
        let numbers = Dictionary(uniqueKeysWithValues: pipeline.steps.enumerated().map { ($1.id, $0 + 1) })
        let conditional: [UUID: Counters]
        do throws(StepStop) {
            conditional = try counters(for: steps, items: items, order: order, numbers: numbers)
        } catch {
            return stopped(items, Task.isCancelled ? "Cancelled" : error.message)
        }
        let run = Run(steps: steps, numbers: numbers, templates: parsedTemplates(steps), regexes: preparedRegexes(steps),
                      context: context, all: Counters(items: items, order: order, matches: nil), conditional: conditional)

        var proposals: [RenameProposal] = []
        proposals.reserveCapacity(items.count)
        for index in items.indices {
            // A newer preview replaces this one (its result is thrown away).
            if Task.isCancelled { return stopped(items, "Cancelled") }
            do throws(StepStop) {
                proposals.append(try run.propose(items[index], at: index))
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
    struct StepStop: Error { let message: String }

    /// What every file's run through the steps shares.
    private struct Run {
        let steps: [RenameStep]
        /// Each step's number as the user sees it (counting disabled steps).
        let numbers: [UUID: Int]
        let templates: [UUID: Template]
        let regexes: [UUID: RegexStep.Prepared]
        let context: RenameContext
        /// Every item's position in the sort order, overall and in its folder.
        let all: Counters
        /// For steps with a condition: which items match, and their positions among the matching ones.
        let conditional: [UUID: Counters]

        func propose(_ item: FileItem, at index: Int) throws(StepStop) -> RenameProposal {
            var warnings: [String] = []
            var parts = item.isDirectory ? NameParts(stem: item.name, ext: "") : item.nameParts(context.extensionPolicy)
            for step in steps {
                let counters = conditional[step.id] ?? all
                if let matches = counters.matches, !matches[index] { continue }
                let (counter, folderIndex) = (counters.global[index] + 1, counters.folder[index])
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
            case let .renumber(options):
                if !StepLimits.renumberBlock.contains(options.block) {
                    return "Step \(position): the number position must be the last or 1–6."
                }
                if !StepLimits.renumberAmount.contains(options.amount) {
                    return "Step \(position): the amount is out of range (±\(StepLimits.renumberAmount.upperBound.formatted()))."
                }
            default:
                break
            }
            if let problem = step.condition?.problem { return "Step \(position): \(problem)" }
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
}
