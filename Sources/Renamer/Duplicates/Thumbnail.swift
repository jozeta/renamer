import SwiftUI
import AppKit
@preconcurrency import QuickLookThumbnailing
import UniformTypeIdentifiers
import FileCore

/// A small preview for local images, the file's icon otherwise. Never made for cloud placeholders
/// (that would download them).
struct Thumbnail: View {
    let item: FileItem
    var size: CGFloat = 32
    @State private var image: NSImage?

    private var wantsPreview: Bool {
        !item.isCloudPlaceholder && (item.contentType?.conforms(to: .image) ?? false)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: item.url) {
            image = nil  // a reused row must not keep the previous file's picture
            guard wantsPreview else { return }
            let request = QLThumbnailGenerator.Request(
                fileAt: item.url, size: CGSize(width: size, height: size),
                scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
            if let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                image = thumbnail.nsImage
            }
        }
    }
}
