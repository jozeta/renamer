import SwiftUI
import FileCore
import DuplicateEngine

/// Settings → Duplicates: what a duplicate search compares, and how likely-related files are scored.
struct DuplicatesSettings: View {
    @Bindable var settings: AppSettings

    private static let sizes: [(String, Int64)] = [
        ("Any size", 1), ("1 KB", 1_000), ("100 KB", 100_000), ("1 MB", 1_000_000), ("10 MB", 10_000_000), ("100 MB", 100_000_000),
    ]

    private var options: Binding<DuplicateScanOptions> { $settings.duplicateOptions }

    var body: some View {
        Form {
            LGSettingsSection("Compare") {
                LGSettingsRow("Identical content", description: "Files with the same hash score 100. SHA-1 and MD5 only "
                              + "match lists made by other tools; they are not collision resistant.") {
                    HStack {
                        Toggle("Identical content", isOn: options.findExact).labelsHidden()
                        Picker("Hash", selection: options.algorithm) {
                            ForEach(HashAlgorithm.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(!settings.duplicateOptions.findExact)
                    }
                }
                LGSettingsRow("Likely related",
                              description: "Similar names, sizes, dates and photo details. Scored 1–99 with the evidence; never 100.") {
                    Toggle("Likely related", isOn: options.findSimilarNames).labelsHidden()
                }
                LGSettingsRow("Show from score",
                              description: "Likely-related groups scoring less are hidden. 90–99 very high, 75–89 high, 50–74 possible.") {
                    Stepper("\(settings.duplicateOptions.scoring.minimumScore)", value: options.scoring.minimumScore, in: 1...99)
                        .monospacedDigit()
                }
                LGSettingsRow("Smallest file", description: "Smaller files are left out.") {
                    Picker("Smallest file", selection: options.minimumSize) {
                        ForEach(Self.sizes, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                LGSettingsRow("Empty files", description: "Zero-byte files are listed as their own group.") {
                    Toggle("Empty files", isOn: options.includeEmptyFiles).labelsHidden()
                }
                LGSettingsRow("Files read at once", description: "More is faster on SSDs; 1–2 suits hard drives and network volumes.") {
                    Stepper("\(settings.duplicateOptions.concurrency)", value: options.concurrency, in: 1...16)
                        .monospacedDigit()
                }
            }
            LGSettingsSection("Scoring", footer: "Points per signal for likely-related files. The total is capped at 99.") {
                weight("Same name", "Apart from copy markers such as “ (1)” and “ copy”.", \.sameName)
                weight("Similar name", "At least as alike as the threshold below.", \.similarName)
                LGSettingsRow("Name threshold", description: "How alike two names must be to count as similar.") {
                    Stepper("\(Int((settings.duplicateOptions.scoring.nameThreshold * 100).rounded())) %",
                            value: options.scoring.nameThreshold, in: 0.5...1, step: 0.05)
                        .monospacedDigit()
                }
                weight("Same size", nil, \.sameSize)
                weight("Similar size", "Within 10 %.", \.similarSize)
                weight("Same type", nil, \.sameType)
                weight("Modified together", "Within \(Int(settings.duplicateOptions.scoring.dateTolerance)) seconds.", \.sameDates)
                weight("Same image size", nil, \.sameImageSize)
                weight("Taken together", "Same capture time, and the same camera when both say.", \.sameCapture)
            }
            LGSettingsResetRow(action: { settings.resetToDefaults() })
        }
        .formStyle(.grouped)
    }

    private func weight(_ label: String, _ description: String?, _ path: WritableKeyPath<ScoringConfiguration, Int>) -> some View {
        LGSettingsRow(label, description: description) {
            Stepper("\(settings.duplicateOptions.scoring[keyPath: path])",
                    value: Binding(get: { settings.duplicateOptions.scoring[keyPath: path] },
                                   set: { settings.duplicateOptions.scoring[keyPath: path] = $0 }),
                    in: 0...100, step: 5)
                .monospacedDigit()
        }
    }
}
