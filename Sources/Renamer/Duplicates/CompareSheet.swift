import SwiftUI
import AppKit
@preconcurrency import QuickLookThumbnailing
import FileCore
import DuplicateEngine

/// Two to four files of a group side by side: one zoom and pan for all, the details that differ
/// highlighted, and the same remove choices as the group's table.
struct CompareSheet: View {
    let group: DuplicateGroup
    let files: [FileItem]
    @Bindable var model: DuplicatesModel
    let done: () -> Void

    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize?
    @State private var onlyDifferences = true
    @State private var metadata: [URL: ImageMetadata?] = [:]

    private static let zoomRange: ClosedRange<CGFloat> = 1...8

    private var rows: [CompareDetails.Row] {
        let all = CompareDetails.rows(files, metadata: metadata)
        return onlyDifferences ? all.filter(\.differs) : all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Compare \(files.count) of \(group.files.count) files").font(.title2.bold())
                Spacer()
                zoomControls
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(files) { file in
                    CompareColumn(file: file, isKept: file.url == model.keeper(of: group), zoom: zoom, offset: offset,
                                  model: model)
                }
            }
            .gesture(pan)
            details
            HStack {
                Toggle("Show only differences", isOn: $onlyDifferences)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 760, idealWidth: 1_000, minHeight: 560, idealHeight: 720)
        .task(id: files.map(\.url)) { metadata = await Self.readMetadata(files) }
    }

    private var zoomControls: some View {
        HStack(spacing: 6) {
            Button("Fit") { setZoom(1) }.disabled(zoom == 1)
            Button { setZoom(zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(zoom <= Self.zoomRange.lowerBound)
                .accessibilityLabel("Zoom Out")
                .keyboardShortcut("-")
            Text("\(Int((zoom * 100).rounded())) %").monospacedDigit().frame(minWidth: 48)
                .accessibilityLabel("Zoom \(Int((zoom * 100).rounded())) percent of fit")
            Button { setZoom(zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(zoom >= Self.zoomRange.upperBound)
                .accessibilityLabel("Zoom In")
                .keyboardShortcut("=")
        }
        .help("One zoom for all files. Drag a picture to move all of them.")
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard zoom > 1 else { return }
                let start = dragStart ?? offset
                dragStart = start
                offset = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        if zoom == 1 { offset = .zero }
    }

    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
            if rows.isEmpty {
                Text(onlyDifferences ? "No differences in the details shown." : "No details.").foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                GridRow {
                    Text(row.id).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    ForEach(Array(row.values.enumerated()), id: \.offset) { _, value in
                        Text(value)
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                            .padding(.horizontal, 4)
                            .background(row.differs ? Color.orange.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help(value)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(row.id): \(row.values.joined(separator: ", "))\(row.differs ? ", differs" : "")")
            }
        }
        .monospacedDigit()
    }

    /// Image details, read off the main thread; never for cloud placeholders.
    private static func readMetadata(_ files: [FileItem]) async -> [URL: ImageMetadata?] {
        let local = files.filter { !$0.isCloudPlaceholder }.map(\.url)
        return await Task.detached(priority: .userInitiated) {
            Dictionary(local.map { ($0, ImageMetadataReader.read($0)) }) { first, _ in first }
        }.value
    }
}

/// One file in the compare sheet: its picture at the shared zoom, its name and its remove choice.
private struct CompareColumn: View {
    let file: FileItem
    let isKept: Bool
    let zoom: CGFloat
    let offset: CGSize
    @Bindable var model: DuplicatesModel
    @State private var image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            picture
                .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(file.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(file.url.path)
            HStack(spacing: 6) {
                if let reason = model.lockReason(file.url) {
                    Label("Locked", systemImage: "lock.fill").foregroundStyle(.secondary).help(reason)
                } else {
                    Toggle("Remove", isOn: Binding(get: { model.isSelected(file.url) }, set: { _ in model.toggle(file.url) }))
                        .disabled(model.isRemoving)
                        .accessibilityLabel("Remove \(file.name)")
                }
                if isKept { LGChip("Kept by the rules", status: .ok) }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: file.url) { image = await Self.thumbnail(file) }
    }

    @ViewBuilder private var picture: some View {
        if file.isCloudPlaceholder {
            Text("In iCloud, not downloaded").foregroundStyle(.secondary)
        } else if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(zoom)
                .offset(offset)
                .accessibilityLabel("Picture of \(file.name)")
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path)).resizable().scaledToFit().frame(width: 64, height: 64)
                .accessibilityHidden(true)
        }
    }

    /// A large preview from Quick Look (images, PDFs, videos …), so zooming in stays sharp.
    private static func thumbnail(_ file: FileItem) async -> NSImage? {
        guard !file.isCloudPlaceholder else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 2_048, height: 2_048), scale: 1,
                                                   representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}
