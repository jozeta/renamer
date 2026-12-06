import SwiftUI

/// The running search: its stage, one bar for the whole search, what it is doing and the time left.
struct SearchProgressView: View {
    let progress: SearchProgress
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            LGStateView(.loading, title: progress.label)
                .frame(maxHeight: 180)
            Group {
                if progress.current == .collecting {
                    // How many files there are isn't known until the folders are listed.
                    ProgressView()
                        .progressViewStyle(.linear)
                } else {
                    ProgressView(value: progress.fraction)
                }
            }
            .frame(width: 360)
            .accessibilityLabel("Search progress")
            .accessibilityValue(progress.current == .collecting ? progress.detail : "\(Int(progress.fraction * 100)) percent")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 4) {
                    Text(progress.detail.isEmpty ? " " : progress.detail)
                    Text(progress.timeLeft(now: context.date) ?? " ")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
        }
        .padding()
    }
}
