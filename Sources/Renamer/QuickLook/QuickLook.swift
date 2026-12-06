import AppKit
import QuickLookUI
import SwiftUI
import FileCore

/// The Quick Look panel for the main window. Each list offers its selected files as they change;
/// Space on a list, View → Quick Look (⌘Y) or a context menu opens the panel, and an open panel
/// follows the selection, as in Finder.
@MainActor
final class QuickLook: NSResponder, @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    static let shared = QuickLook()

    /// What a list last offered.
    private var urls: [URL] = []

    /// The files that may be shown: never cloud placeholders (previewing would download them), and
    /// only files still there. Folders preview as in Finder.
    nonisolated static func previewable(_ items: [FileItem],
                                        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [URL] {
        items.filter { !$0.isCloudPlaceholder && exists($0.url) }.map(\.url)
    }

    /// A list's selection changed: an open panel shows the new files.
    func offer(_ items: [FileItem]) {
        urls = Self.previewable(items)
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible,
              panel.dataSource === self else { return }
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    /// Opens the panel with these files, or closes it when it is open.
    func toggle(_ items: [FileItem]) {
        urls = Self.previewable(items)
        toggleOffered()
    }

    /// Opens or closes the panel with what a list last offered (View → Quick Look).
    func toggleOffered() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else if !urls.isEmpty {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Puts this controller after the window in its responder chain, where the panel looks for it.
    func attach(to window: NSWindow) {
        guard window.nextResponder !== self else { return }
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    // MARK: Panel control

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls.indices.contains(index) ? urls[index] as NSURL : nil
    }
}

/// Attaches Quick Look to the window this view is in.
struct QuickLookHost: NSViewRepresentable {
    func makeNSView(context: Context) -> HostView { HostView() }
    func updateNSView(_ nsView: HostView, context: Context) {}

    final class HostView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { QuickLook.shared.attach(to: window) }
        }
    }
}

extension View {
    /// Offers a list's selected files to Quick Look and opens it with Space.
    func quickLook(_ selected: @escaping () -> [FileItem], selection: some Equatable) -> some View {
        self
            .onChange(of: selection) { QuickLook.shared.offer(selected()) }
            .onKeyPress(.space) {
                QuickLook.shared.toggle(selected())
                return .handled
            }
    }
}

extension Notification.Name {
    static let quickLookCommand = Notification.Name("renamer.quickLook")
}
