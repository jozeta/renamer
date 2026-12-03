import Foundation

/// The difference between an old and a new name, character by character, for highlighting.
public struct NameDiff: Equatable, Sendable {
    public enum Part: Equatable, Sendable {
        case same(String)
        case added(String)
        case removed(String)
    }

    public let parts: [Part]

    public var oldText: String {
        parts.compactMap { if case .added = $0 { nil } else { $0.text } }.joined()
    }

    public var newText: String {
        parts.compactMap { if case .removed = $0 { nil } else { $0.text } }.joined()
    }

    public static func between(_ old: String, _ new: String) -> NameDiff {
        let oldCharacters = Array(old)
        let newCharacters = Array(new)
        let difference = newCharacters.difference(from: oldCharacters)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }

        // Walk both strings: removals come before insertions at the same place.
        var parts: [Part] = []
        func append(_ part: Part) {
            if let last = parts.last, let merged = last.merging(part) {
                parts[parts.count - 1] = merged
            } else {
                parts.append(part)
            }
        }
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldCharacters.count || newIndex < newCharacters.count {
            if oldIndex < oldCharacters.count && removed.contains(oldIndex) {
                append(.removed(String(oldCharacters[oldIndex]))); oldIndex += 1
            } else if newIndex < newCharacters.count && inserted.contains(newIndex) {
                append(.added(String(newCharacters[newIndex]))); newIndex += 1
            } else {
                if oldIndex < oldCharacters.count { append(.same(String(oldCharacters[oldIndex]))) }
                oldIndex += 1
                newIndex += 1
            }
        }
        return NameDiff(parts: parts)
    }
}

extension NameDiff.Part {
    var text: String {
        switch self {
        case .same(let text), .added(let text), .removed(let text): text
        }
    }

    func merging(_ other: NameDiff.Part) -> NameDiff.Part? {
        switch (self, other) {
        case let (.same(lhs), .same(rhs)): .same(lhs + rhs)
        case let (.added(lhs), .added(rhs)): .added(lhs + rhs)
        case let (.removed(lhs), .removed(rhs)): .removed(lhs + rhs)
        default: nil
        }
    }
}
