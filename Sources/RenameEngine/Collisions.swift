import Foundation
import FileCore

/// What happens when new names collide (with each other or with a file already there).
public enum CollisionPolicy: String, Codable, Sendable, CaseIterable {
    /// Shown as a problem; those files aren't renamed.
    case report
    /// "photo (2).jpg"
    case parenthesised
    /// "photo_2.jpg"
    case underscore
    /// "photo (b).jpg"
    case letter

    public var label: String {
        switch self {
        case .report: "Show as a problem"
        case .parenthesised: "Add (2), (3) …"
        case .underscore: "Add _2, _3 …"
        case .letter: "Add (b), (c) …"
        }
    }

    /// The text added for the `number`-th file with a name (2 is the first one changed).
    func distinguisher(_ number: Int) -> String {
        switch self {
        case .report, .parenthesised: " (\(number))"
        case .underscore: "_\(number)"
        case .letter: " (\(NumberOptions.letters(number)))"
        }
    }

    /// The name with the distinguisher before the extension (at the end for folders and names
    /// without one, such as ".env").
    func name(_ name: String, adding added: String, isFolder: Bool) -> String {
        guard !isFolder, let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name + added }
        return String(name[..<dot]) + added + String(name[dot...])
    }
}

/// Works out distinguishers for proposals whose new names collide. Used by the `Validator`, which
/// knows the folders' contents and which names stay.
enum CollisionResolver {
    /// The highest number tried for one name before giving up (the collision is then reported).
    static let maximumNumber = 10_000

    /// How names are compared in a proposal's folder.
    struct Lookup {
        /// A name's comparison key in the folder of the proposal at this index.
        let key: (Int, String) -> String
        /// Whether a key is held by a name that isn't changing.
        let isTaken: (Int, String) -> Bool
    }

    /// For each index whose name must change: the new name and the added text. Within each target
    /// the first proposal (input order) keeps the name unless it is taken.
    static func resolve(_ changing: [Int], names: [String], proposals: [RenameProposal], policy: CollisionPolicy,
                        lookup: Lookup) -> [Int: (name: String, added: String)] {
        let (key, isTaken) = (lookup.key, lookup.isTaken)
        guard policy != .report else { return [:] }
        var used = Set<String>()
        var order: [String] = []
        var groups: [String: [Int]] = [:]
        for index in changing {
            let target = key(index, names[index])
            used.insert(target)
            if groups[target] == nil { order.append(target) }
            groups[target, default: []].append(index)
        }

        var result: [Int: (name: String, added: String)] = [:]
        for target in order {
            if Task.isCancelled { return result }
            let members = groups[target] ?? []
            let firstKeeps = !isTaken(members[0], target)
            // Members share the target's key, so a number found taken for one is taken for the next:
            // each search resumes where the last one stopped.
            var next = 2
            for (position, index) in members.enumerated() where !(position == 0 && firstKeeps) {
                guard next <= maximumNumber else { break }
                for number in next...maximumNumber {
                    next = number + 1
                    let added = policy.distinguisher(number)
                    let candidate = policy.name(names[index], adding: added, isFolder: proposals[index].item.isDirectory)
                    let candidateKey = key(index, candidate)
                    if !used.contains(candidateKey) && !isTaken(index, candidateKey) {
                        used.insert(candidateKey)
                        result[index] = (candidate, added)
                        break
                    }
                }
            }
        }
        return result
    }
}
