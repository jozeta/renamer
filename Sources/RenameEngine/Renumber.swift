import Foundation

/// Settings of a Renumber step: add `amount` to the `block`-th run of digits (0 = the last).
public struct RenumberOptions: Codable, Sendable, Equatable {
    /// 1 to 6 counts runs of digits from the start; 0 is the last one.
    public var block: Int
    public var amount: Int

    public init(block: Int = 0, amount: Int = 1) {
        self.block = block
        self.amount = amount
    }
}

/// Changes a number already in a name, keeping at least its digit count ("0012" + 100 = "0112").
public enum Renumber {
    public static func apply(_ options: RenumberOptions, to text: String) -> (text: String, warning: String?) {
        let runs = digitRuns(in: text)
        let index = options.block == 0 ? runs.count - 1 : options.block - 1
        guard runs.indices.contains(index) else { return (text, nil) }
        let range = runs[index]
        let digits = String(text[range])
        // A run too long for an Int is left alone, like a missing one.
        guard let value = Int(digits) else { return (text, nil) }
        let (sum, overflow) = value.addingReportingOverflow(options.amount)
        guard !overflow, sum >= 0 else {
            let change = "\(options.amount < 0 ? "minus" : "plus") \(options.amount.magnitude)"
            let outcome = options.amount < 0 ? "is below zero" : "is too large"
            return (text, "“\(digits)” \(change) \(outcome), so it is left as it is.")
        }
        let written = String(sum)
        let padded = String(repeating: "0", count: max(0, digits.count - written.count)) + written
        return (text.replacingCharacters(in: range, with: padded), nil)
    }

    /// Ranges of ASCII digit runs, in order.
    private static func digitRuns(in text: String) -> [Range<String.Index>] {
        var runs: [Range<String.Index>] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let isDigit = ("0"..."9").contains(text[index])
            if isDigit, start == nil { start = index }
            if !isDigit, let begun = start {
                runs.append(begun..<index)
                start = nil
            }
            index = text.index(after: index)
        }
        if let begun = start { runs.append(begun..<text.endIndex) }
        return runs
    }
}
