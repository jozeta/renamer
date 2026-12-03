import SwiftUI
import AppKit
import FileCore

@main
struct RenamerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings()
    @Environment(\.openWindow) private var openWindow

    init() {
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        // One workspace window: files opened from Finder join its list instead of opening new windows.
        Window("renamer", id: "main") {
            MainWindow(settings: settings)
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
                Button("Show or Hide Inspector") {
                    NotificationCenter.default.post(name: .toggleInspectorCommand, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView(settings: settings)
        }

        Window("About renamer", id: "about") {
            LGAboutView(appName: "renamer", version: AppVersion.current, whatsNew: [
                "Add files and folders by dropping them or with ⌘O, and see their details.",
                "Protected folders keep system and app files out of reach.",
            ])
            .padding(LadaGlass.Spacing.l)
            .frame(width: 380)
        }
        .windowResizability(.contentSize)
    }
}
