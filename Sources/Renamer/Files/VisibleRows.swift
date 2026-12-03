import Foundation
import Observation
import FileCore
import RenameEngine

/// The rows the file table shows: the list filtered by the preview and sorted. Sorting 100,000
/// names takes a second or more, so a large list is sorted off the main thread, one sort at a
/// time: requests made while a sort runs are merged, and only the newest of them runs next. A
/// result that is out of date when it arrives is dropped.
@Observable @MainActor
final class VisibleRows {
    /// Below this many rows the work is quick enough to do at once (no flash of an old order).
    static let inlineLimit = 2_000

    private struct Request: Sendable {
        let items: [FileItem]
        let proposals: [URL: RenameProposal]
        let filter: PreviewFilter
        let sort: [KeyPathComparator<FileItem>]
    }

    private(set) var items: [FileItem] = []
    /// Background sorts started so far (for tests).
    private(set) var sortsRun = 0
    private var generation = 0
    private var pending: Request?
    private var task: Task<Void, Never>?

    func update(items all: [FileItem], proposals: [URL: RenameProposal], filter: PreviewFilter,
                sort: [KeyPathComparator<FileItem>]) {
        generation += 1
        let request = Request(items: all, proposals: proposals, filter: filter, sort: sort)
        if all.count <= Self.inlineLimit {
            pending = nil
            items = Self.rows(request)
            return
        }
        pending = request
        if task == nil { startNext() }
    }

    /// Waits until the newest request has been applied (for tests).
    func waitUntilCurrent() async {
        while let task { await task.value }
    }

    private func startNext() {
        guard let request = pending else {
            task = nil
            return
        }
        pending = nil
        sortsRun += 1
        let current = generation
        task = Task { [weak self] in
            let rows = await Task.detached(priority: .userInitiated) { Self.rows(request) }.value
            guard let self else { return }
            if self.generation == current { self.items = rows }
            self.startNext()
        }
    }

    private nonisolated static func rows(_ request: Request) -> [FileItem] {
        let filtered = request.filter == .all ? request.items
            : request.items.filter { request.filter.includes(request.proposals[$0.id]) }
        return filtered.sorted(using: request.sort)
    }
}
