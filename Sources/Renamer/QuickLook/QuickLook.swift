import AppKit
import QuickLookUI
import SwiftUI
import FileCore

/// The Quick Look panel for the main window. Each list offers its selected files as they change;
/// Space on a list, View → Quick Look (⌘Y) or a context menu opens the panel, and an open panel
/// follows the selection, as in Finder.
@MainActor
final class QuickLook: NSResponder, @preconcurrency QLPreviewPanelDataSource {
    static let shared = QuickLook()

    /// The files the panel shows, read from `source` only while it is open.
    private var urls: [URL] = []
    /// The selection of the list used last; cheap to keep, read only when the panel needs it.
    private var source: (() -> [FileItem])?

    /// The files that may be shown: never cloud placeholders (previewing would download them).
    /// Folders preview as in Finder; a file removed since shows the panel's own "missing" view.
    nonisolated static func previewable(_ items: [FileItem]) -> [URL] {
        items.filter { !$0.isCloudPlaceholder }.map(\.url)
    }

    private var panelIsOpen: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false)
    }

    /// A list's selection changed. Nothing is read unless the panel is open, which then follows it.
    func offer(_ selected: @escaping () -> [FileItem]) {
        source = selected
        guard panelIsOpen, let panel = QLPreviewPanel.shared(), panel.dataSource === self else { return }
        urls = Self.previewable(selected())
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    /// Opens the panel with this list's selection, or closes it when it is open.
    func toggle(_ selected: @escaping () -> [FileItem]) {
        source = selected
        toggleOffered()
    }

    /// Opens or closes the panel with the selection of the list used last (View → Quick Look).
    func toggleOffered() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        urls = Self.previewable(source?() ?? [])
        if !urls.isEmpty { panel.makeKeyAndOrderFront(nil) }
    }

    /// Puts this controller after the window in its responder chain, where the panel looks for it.
    func attach(to window: NSWindow) {
        guard window.nextResponder !== self else { return }
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    // MARK: Panel control

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    // The panel calls these on the main thread.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.reloadData()
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil }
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
            .onChange(of: selection) { QuickLook.shared.offer(selected) }
            .onKeyPress(.space) {
                QuickLook.shared.toggle(selected)
                return .handled
            }
    }
}
