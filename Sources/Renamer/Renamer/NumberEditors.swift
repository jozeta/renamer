import SwiftUI
import RenameEngine

struct NumberEditor: View {
    @Binding var options: NumberOptions

    var body: some View {
        Stepper("Start at \(options.start)", value: $options.start, in: StepLimits.start)
        Stepper("Step \(options.increment)", value: $options.increment, in: StepLimits.increment)
        Picker("Style", selection: $options.style) {
            ForEach(NumberStyle.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Stepper("Digits: \(options.padding) (\(options.text(at: 0)))", value: $options.padding, in: StepLimits.padding)
            .disabled(!options.style.isPadded)
        Stepper("Use each number \(options.repeatEach) \(options.repeatEach == 1 ? "time" : "times")",
                value: $options.repeatEach, in: StepLimits.repeatEach)
        Stepper(options.restartAfter == 0 ? "Never start again" : "Start again after \(options.restartAfter) numbers",
                value: $options.restartAfter, in: StepLimits.restartAfter)
        Picker("Position", selection: $options.position) {
            Text("After the name").tag(NumberPosition.suffix)
            Text("Before the name").tag(NumberPosition.prefix)
        }
        TextField("Separator", text: $options.separator, prompt: Text("none"))
        Toggle("Start again in each folder", isOn: $options.resetPerFolder)
    }
}

struct RenumberEditor: View {
    @Binding var options: RenumberOptions

    var body: some View {
        Picker("Number", selection: $options.block) {
            Text("The last number").tag(0)
            ForEach(1...6, id: \.self) { Text(ordinal($0) + " number").tag($0) }
        }
        TextField("Add", value: amount, format: .number.grouping(.never))
            .help("A negative amount subtracts. Zeros at the start stay: 0012 plus 100 is 0112.")
        Text("“IMG_0012” plus 100 becomes “IMG_0112”. A result below zero leaves the name as it is.")
            .foregroundStyle(.secondary)
    }

    /// The amount, kept in the range presets accept (a typed Int.min would crash the summary).
    private var amount: Binding<Int> {
        let range = StepLimits.renumberAmount
        return Binding(get: { options.amount }, set: { options.amount = min(max($0, range.lowerBound), range.upperBound) })
    }

    private func ordinal(_ value: Int) -> String {
        ["First", "Second", "Third", "Fourth", "Fifth", "Sixth"][value - 1]
    }
}
