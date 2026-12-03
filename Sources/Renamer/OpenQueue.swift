import AppKit
import Observation

/// Files handed to the app by Finder (Open With, a drop on the Dock icon). They may arrive before
/// the window exists, so they wait here until the window takes them.
@MainActor
@Observable
final class OpenQueue {
    static let shared = OpenQueue()

    private(set) var pending: [URL] = []

    func enqueue(_ urls: [URL]) {
        pending += urls.filter(\.isFileURL)
    }

    func drain() -> [URL] {
        defer { pending = [] }
        return pending
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { OpenQueue.shared.enqueue(urls) }
    }
}
