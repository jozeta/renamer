import Foundation
import FileCore

extension PipelineEngine {
    // MARK: Ordering

    /// Positions in the sort order, overall and within each folder, of all items or of those a step's
    /// condition matches (`matches`; other items get -1).
    struct Counters {
        let matches: [Bool]?
        let global: [Int]
        let folder: [Int]

        init(items: [FileItem], order: [Int], matches: [Bool]?) {
            var global = Array(repeating: -1, count: items.count)
            var folder = Array(repeating: -1, count: items.count)
            var perFolder: [URL: Int] = [:]
            var position = 0
            for index in order where matches?[index] ?? true {
                global[index] = position
                position += 1
                let parent = items[index].url.deletingLastPathComponent()
                folder[index] = perFolder[parent, default: 0]
                perFolder[parent, default: 0] += 1
            }
            self.matches = matches
            self.global = global
            self.folder = folder
        }
    }

    /// Counters for each step with a condition, its condition checked once per item.
    static func counters(for steps: [RenameStep], items: [FileItem], order: [Int],
                         numbers: [UUID: Int]) throws(StepStop) -> [UUID: Counters] {
        var result: [UUID: Counters] = [:]
        for step in steps {
            guard let condition = step.condition, !condition.criteria.isEmpty else { continue }
            let number = numbers[step.id] ?? 0
            do throws(RegexError) {
                let regexes = try condition.prepared()
                var matches: [Bool] = []
                matches.reserveCapacity(items.count)
                for item in items {
                    if Task.isCancelled { throw RegexError.cancelled }
                    matches.append(try condition.matches(item, regexes: regexes))
                }
                result[step.id] = Counters(items: items, order: order, matches: matches)
            } catch {
                throw StepStop(message: "Step \(number), condition: \(error.message)")
            }
        }
        return result
    }

    /// Item indexes in the pipeline's sort order.
    static func sortOrder(of items: [FileItem], pipeline: Pipeline, context: RenameContext) -> [Int] {
        let exifDates: [Date?] = pipeline.sort == .exifDate
            ? items.map { $0.isCloudPlaceholder ? nil : context.imageMetadata($0.url)?.captureDate } : []
        let order = items.indices.sorted { lhs, rhs in
            let result = compare(items[lhs], items[rhs], key: pipeline.sort, ascending: pipeline.ascending,
                                 exif: exifDates.isEmpty ? nil : (exifDates[lhs], exifDates[rhs]))
            if result == .orderedSame { return pipeline.ascending || pipeline.sort != .added ? lhs < rhs : lhs > rhs }
            return result == .orderedAscending
        }
        return order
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
