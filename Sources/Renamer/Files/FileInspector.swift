import SwiftUI
import FileCore

/// Details of the selected file, including what an image says about itself.
struct FileInspector: View {
    let item: FileItem?
    let selectionCount: Int
    let settings: AppSettings
    @State private var image: ImageMetadata?

    var body: some View {
        Group {
            if let item {
                details(item)
            } else {
                LGStateView(.empty, title: selectionCount > 1 ? "\(selectionCount) items selected" : "No selection",
                            message: selectionCount > 1 ? nil : "Select a file to see its details.")
            }
        }
        .task(id: item?.id) {
            image = nil
            guard let item, !item.isDirectory, !item.isCloudPlaceholder else { return }
            let url = item.url
            image = await Task.detached(priority: .utility) { ImageMetadataReader.read(url) }.value
        }
    }

    private func details(_ item: FileItem) -> some View {
        Form {
            Section("File") {
                LabeledContent("Name") { Text(item.name).textSelection(.enabled) }
                LabeledContent("Folder") {
                    Text(item.url.deletingLastPathComponent().path).lineLimit(3).textSelection(.enabled)
                }
                LabeledContent("Extension", value: item.nameParts(settings.extensionPolicy).ext)
                LabeledContent("Kind", value: item.contentType?.localizedDescription ?? "—")
                if !item.isDirectory {
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                }
            }
            Section("Dates") {
                dateRow("Created", item.created)
                dateRow("Modified", item.modified)
                dateRow("Accessed", item.accessed)
            }
            if let image {
                Section("Image") {
                    if let width = image.pixelWidth, let height = image.pixelHeight {
                        LabeledContent("Dimensions", value: "\(width) × \(height)")
                    }
                    dateRow("Captured", image.captureDate)
                    if let make = image.cameraMake { LabeledContent("Camera make", value: make) }
                    if let model = image.cameraModel { LabeledContent("Camera model", value: model) }
                }
            }
            Section("Status") {
                StatusChips(item: item, protected: settings.protectedPaths)
                if let rule = settings.protectedPaths.protection(for: item.url), rule.kind == .deny {
                    Text("Protected by “\(rule.path)”.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func dateRow(_ label: String, _ date: Date?) -> some View {
        LabeledContent(label) {
            if let date {
                Text(date, format: .dateTime.year().month().day().hour().minute().second())
            } else {
                Text("—")
            }
        }
    }
}
