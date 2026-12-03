import SwiftUI
import AppKit
import FileCore

struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        TabView {
            ScanningSettings(settings: settings)
                .tabItem { Label("Scanning", systemImage: "folder.badge.gearshape") }
            SafetySettings(settings: settings)
                .tabItem { Label("Safety", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 460)
    }
}

private struct ScanningSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            LGSettingsSection("Folders", footer: "Used when you add a folder to the list.") {
                LGSettingsRow("Scan subfolders") {
                    Toggle("Scan subfolders", isOn: $settings.scanOptions.recursive).labelsHidden()
                }
                LGSettingsRow("Include hidden files", description: "Files and folders whose names start with a dot.") {
                    Toggle("Include hidden files", isOn: $settings.scanOptions.includeHidden).labelsHidden()
                }
                LGSettingsRow("Look inside packages", description: "Off: apps and libraries count as one item.") {
                    Toggle("Look inside packages", isOn: $settings.scanOptions.descendIntoPackages).labelsHidden()
                }
                LGSettingsRow("Follow symbolic links", description: "Off: links are listed, not followed.") {
                    Toggle("Follow symbolic links", isOn: $settings.scanOptions.followSymlinks).labelsHidden()
                }
                LGSettingsRow("Add folders as items", description: "List the subfolders themselves too, so they can be renamed.") {
                    Toggle("Add folders as items", isOn: $settings.scanOptions.includeFolders).labelsHidden()
                }
            }
            LGSettingsSection("Names") {
                LGSettingsRow("Extension", description: "What counts as the extension of “archive.tar.gz” or “photo.backup.jpg”.") {
                    Picker("Extension", selection: $settings.extensionPolicy) {
                        Text("Last part (tar.gz as one)").tag(ExtensionPolicy.lastWithCompound)
                        Text("Last part only").tag(ExtensionPolicy.lastOnly)
                        Text("Everything after the first dot").tag(ExtensionPolicy.afterFirstDot)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            LGSettingsResetRow(action: settings.resetToDefaults)
        }
        .formStyle(.grouped)
    }
}

private struct SafetySettings: View {
    @Bindable var settings: AppSettings
    @State private var selection: Set<Int> = []

    var body: some View {
        Form {
            LGSettingsSection("Protected folders",
                              footer: """
                              Nothing inside a protected folder can be renamed or removed. The most specific \
                              entry wins, so an allowed folder inside a protected one stays usable.
                              """) {
                Table(rows, selection: $selection) {
                    TableColumn("Folder") { row in
                        Text(row.rule.path).lineLimit(1).truncationMode(.middle).help(row.rule.path)
                    }
                    TableColumn("Rule") { row in
                        Picker("Rule for \(row.rule.path)", selection: ruleBinding(row.id)) {
                            Text("Protect").tag(PathRule.Kind.deny)
                            Text("Allow").tag(PathRule.Kind.allow)
                        }
                        .labelsHidden()
                    }
                    .width(110)
                }
                .frame(minHeight: 220)
                HStack {
                    Button("Add Folder…", action: addFolder)
                    Button("Remove", action: removeSelected).disabled(selection.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }

    private struct RuleRow: Identifiable {
        let id: Int
        let rule: PathRule
    }

    private var rows: [RuleRow] {
        settings.protectedRules.indices.map { RuleRow(id: $0, rule: settings.protectedRules[$0]) }
    }

    private func ruleBinding(_ index: Int) -> Binding<PathRule.Kind> {
        Binding(
            get: { settings.protectedRules.indices.contains(index) ? settings.protectedRules[index].kind : .deny },
            set: { if settings.protectedRules.indices.contains(index) { settings.protectedRules[index].kind = $0 } }
        )
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Protect"
        guard panel.runModal() == .OK else { return }
        let existing = Set(settings.protectedRules.map(\.path))
        settings.protectedRules += panel.urls.map(\.path).filter { !existing.contains($0) }
            .map { PathRule(path: $0, kind: .deny) }
    }

    private func removeSelected() {
        settings.protectedRules = settings.protectedRules.enumerated()
            .filter { !selection.contains($0.offset) }.map(\.element)
        selection = []
    }
}
