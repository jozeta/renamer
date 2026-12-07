import SwiftUI
import AppKit
import FileCore

@main
struct RenamerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings: AppSettings
    @State private var workspace: Workspace
    @Environment(\.openWindow) private var openWindow

    init() {
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _workspace = State(initialValue: Workspace(settings: settings))
    }

    var body: some Scene {
        // One workspace window: files opened from Finder join its list instead of opening new windows.
        Window("renamer", id: "main") {
            MainWindow(workspace: workspace)
        }
        .defaultSize(width: 1240, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About renamer") { openWindow(id: "about") }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { NotificationCenter.default.post(name: .addFilesCommand, object: nil) }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .sidebar) {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) {
                        NotificationCenter.default.post(name: .showSectionCommand, object: section.rawValue)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
                Button("Quick Look") { QuickLook.shared.toggleOffered() }
                    .keyboardShortcut("y")
                Button("Show or Hide Inspector") {
                    NotificationCenter.default.post(name: .toggleInspectorCommand, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandMenu("Rename") {
                Button("Rename All…") { NotificationCenter.default.post(name: .renameAllCommand, object: nil) }
                    .keyboardShortcut("r")
                Button("Rename Selected…") { NotificationCenter.default.post(name: .renameSelectedCommand, object: nil) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button("Undo Last Rename…") { NotificationCenter.default.post(name: .undoLastRenameCommand, object: nil) }
                    .keyboardShortcut("z", modifiers: [.command, .option])
            }
            DuplicatesCommands()
        }

        Settings {
            SettingsView(settings: settings, duplicates: workspace.duplicates)
        }

        Window("About renamer", id: "about") {
            LGAboutView(appName: "renamer", version: AppVersion.current, whatsNew: [
                "Build new names from steps: replace, regex, case, numbering, dates, EXIF and templates.",
                "A live preview shows every change and every collision before anything moves.",
                "Renames are journaled and can be undone in History, even after a crash.",
                "Find identical files by hash and likely related ones by name, each with a score that explains itself.",
                "Choose which copies to remove, move them to the Trash after a summary, and put them back from History.",
                "Compare files side by side, preview with Quick Look, lock folders and hide matches that aren't duplicates.",
                "Apply a step to some files only, fix name collisions with (2), and number with letters or Roman numerals.",
            ])
            .padding(LadaGlass.Spacing.l)
            .frame(width: 380)
        }
        .windowResizability(.contentSize)
    }
}

/// The Duplicates menu. Its items work only in the Duplicates section with files chosen; elsewhere
/// they are disabled, so ⌘⌫ still reaches a text field (delete to the start of the line).
struct DuplicatesCommands: Commands {
    @FocusedValue(\.canRemoveDuplicates) private var canRemove

    var body: some Commands {
        CommandMenu("Duplicates") {
            Button("Move Chosen Files to Trash…") {
                NotificationCenter.default.post(name: .trashDuplicatesCommand, object: nil)
            }
            .keyboardShortcut(.delete)
            .disabled(canRemove != true)
            Button("Delete Chosen Files Permanently…") {
                NotificationCenter.default.post(name: .deleteDuplicatesCommand, object: nil)
            }
            .disabled(canRemove != true)
        }
    }
}

extension FocusedValues {
    /// Set by the Duplicates section: true while files are chosen and nothing is being removed.
    @Entry var canRemoveDuplicates: Bool?
}
