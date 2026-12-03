import SwiftUI
import AppKit
import FileCore

@main
struct RenamerApp: App {
    @State private var settings = AppSettings()
    @Environment(\.openWindow) private var openWindow

    init() {
        // A SwiftPM executable starts as a background process; make it a regular app with a window.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("renamer", id: "main") {
            MainWindow(settings: settings)
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About renamer") { openWindow(id: "about") }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") { NotificationCenter.default.post(name: .addFilesCommand, object: nil) }
                    .keyboardShortcut("o")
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
