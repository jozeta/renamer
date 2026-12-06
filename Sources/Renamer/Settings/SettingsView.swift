import SwiftUI
import AppKit
import FileCore
import RenameEngine

struct SettingsView: View {
    @Bindable var settings: AppSettings
    let duplicates: DuplicatesModel

    var body: some View {
        TabView {
            ScanningSettings(settings: settings)
                .tabItem { Label("Scanning", systemImage: "folder.badge.gearshape") }
            RenamerSettings(settings: settings)
                .tabItem { Label("Renamer", systemImage: "character.cursor.ibeam") }
            DuplicatesSettings(settings: settings, duplicates: duplicates)
                .tabItem { Label("Duplicates", systemImage: "square.on.square") }
            SafetySettings(settings: settings)
                .tabItem { Label("Safety", systemImage: "lock.shield") }
        }
        .frame(width: 580, height: 520)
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

private struct RenamerSettings: View {
    @Bindable var settings: AppSettings
    @State private var dateFormat = ""

    private var dateFormatValid: Bool { AppSettings.isValidDateFormat(dateFormat) }

    var body: some View {
        Form {
            LGSettingsSection("New names") {
                LGSettingsRow("Number digits", description: "For numbering and {counter} when a step doesn't set its own.") {
                    Stepper("\(settings.numberPadding) (\(String(repeating: "0", count: settings.numberPadding - 1))1)",
                            value: $settings.numberPadding, in: 1...10)
                        .monospacedDigit()
                }
                LGSettingsRow("Date format", description: "For {created}, {modified}, {date} and {exif.date} without a format. "
                              + "Unicode patterns: yyyy year, MM month, dd day, HH hour. No “/” or “:”.") {
                    VStack(alignment: .trailing, spacing: 2) {
                        TextField("Date format", text: $dateFormat)
                            .labelsHidden()
                            .frame(width: 160)
                            .font(.body.monospaced())
                            .onSubmit(applyDateFormat)
                            .onChange(of: dateFormat) { applyDateFormat() }
                        if dateFormatValid {
                            Text("Today: \(sample)")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Not usable in a filename").font(.caption).foregroundStyle(.red)
                        }
                    }
                }
                LGSettingsRow("Number in order of", description: "The order for a new pipeline; each pipeline can change it.") {
                    Picker("Number in order of", selection: $settings.defaultSort) {
                        Text("Name (2 before 10)").tag(SortKey.naturalName)
                        Text("Name (exact)").tag(SortKey.name)
                        Text("Created").tag(SortKey.created)
                        Text("Modified").tag(SortKey.modified)
                        Text("Size").tag(SortKey.size)
                        Text("Date taken (EXIF)").tag(SortKey.exifDate)
                        Text("Order added").tag(SortKey.added)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            LGSettingsSection("History", footer: "Unfinished operations are always kept, so they can be recovered, "
                                + "and so are failed renames (they say where any file left behind is).") {
                LGSettingsRow("Keep history for",
                              description: "Older finished operations are removed when renamer starts. Failed renames are kept.") {
                    Stepper("\(settings.historyRetentionDays) days", value: $settings.historyRetentionDays, in: 1...3_650)
                        .monospacedDigit()
                }
            }
            LGSettingsResetRow(action: {
                settings.resetToDefaults()
                dateFormat = settings.dateFormat
            })
        }
        .formStyle(.grouped)
        .onAppear { dateFormat = settings.dateFormat }
    }

    /// Today's date in the format, as a rename would write it.
    private var sample: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = dateFormat
        return formatter.string(from: Date())
    }

    /// Only a usable format is saved; the field keeps what you type so you can fix it.
    private func applyDateFormat() {
        if dateFormatValid { settings.dateFormat = dateFormat }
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
