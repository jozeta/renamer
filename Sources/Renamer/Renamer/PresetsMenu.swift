import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FileCore
import RenameEngine

/// Saved pipelines: apply one, save the current steps, import, and manage (rename, export, delete).
struct PresetsMenu: View {
    @Bindable var model: RenamerModel
    let toasts: LGToastCenter
    @State private var saving = false
    @State private var managing = false
    @State private var pendingApply: RenamePreset?

    var body: some View {
        Menu {
            if !model.presets.isEmpty {
                Section("Apply") {
                    ForEach(model.presets) { preset in
                        Button(preset.name) { requestApply(preset) }
                    }
                }
            }
            Button("Save Steps as Preset…") { saving = true }
                .disabled(model.pipeline.steps.isEmpty)
            Button("Import Preset…") { importPreset() }
            if !model.presets.isEmpty {
                Button("Manage Presets…") { managing = true }
            }
        } label: {
            Label("Presets", systemImage: "tray.full")
        }
        .fixedSize()
        .help("Save these steps, apply saved ones, or import a preset file")
        .sheet(isPresented: $saving) {
            SavePresetSheet(model: model, toasts: toasts)
        }
        .sheet(isPresented: $managing) {
            ManagePresetsSheet(model: model, toasts: toasts, importPreset: importPreset)
        }
        .confirmationDialog("Replace the steps with “\(pendingApply?.name ?? "")”?",
                            isPresented: Binding(get: { pendingApply != nil }, set: { if !$0 { pendingApply = nil } }),
                            presenting: pendingApply) { preset in
            Button("Replace Steps") { apply(preset) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The current steps aren't saved as a preset, so they will be gone.")
        }
    }

    /// Applies at once when the current steps are empty or saved; asks first otherwise.
    private func requestApply(_ preset: RenamePreset) {
        if model.pipeline.steps.isEmpty || model.isSavedAsPreset {
            apply(preset)
        } else {
            pendingApply = preset
        }
    }

    private func apply(_ preset: RenamePreset) {
        model.apply(preset)
        toasts.show("Applied “\(preset.name)”", type: .ok)
    }

    private func importPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a renamer preset file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do throws(PresetImportError) {
                let preset = try await model.importPreset(from: url)
                toasts.show("Imported “\(preset.name)”", type: .ok, description: "Apply it from the Presets menu.")
            } catch {
                toasts.show("The preset couldn’t be imported", type: .bad, description: error.message, duration: 8)
            }
        }
    }
}

private struct SavePresetSheet: View {
    @Bindable var model: RenamerModel
    let toasts: LGToastCenter
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var replaces: RenamePreset? {
        model.presets.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        // Checked once per pass: it encodes and checks every step.
        let problem = model.presetProblem
        VStack(alignment: .leading, spacing: 12) {
            Text("Save Steps as Preset").font(.title2.bold())
            TextField("Name", text: $name, prompt: Text("Photos by date"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            if let problem {
                Text("These steps can’t be saved yet. \(problem)")
                    .foregroundStyle(.red)
            } else {
                Text(replaces.map { "Replaces the preset “\($0.name)”." }
                     ?? "\(model.pipeline.steps.count == 1 ? "1 step" : "\(model.pipeline.steps.count) steps") and the numbering order.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(replaces == nil ? "Save" : "Replace", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!(1...PresetCodec.maximumName).contains(trimmed.count) || problem != nil)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func save() {
        guard let preset = model.savePreset(named: name) else { return }
        toasts.show("Saved “\(preset.name)”", type: .ok)
        dismiss()
    }
}

private struct ManagePresetsSheet: View {
    @Bindable var model: RenamerModel
    let toasts: LGToastCenter
    let importPreset: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: RenamePreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Presets").font(.title2.bold())
            List {
                ForEach(model.presets) { preset in
                    PresetRow(preset: preset, rename: { model.renamePreset(preset.id, to: $0) },
                              export: { export(preset) }, delete: { deleting = preset })
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 200)
            HStack {
                Button("Import…", action: importPreset)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 380)
        .confirmationDialog("Delete the preset “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { preset in
            Button("Delete Preset", role: .destructive) { model.deletePreset(preset.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Only the preset is deleted; no files change.")
        }
    }

    private func export(_ preset: RenamePreset) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = preset.name.replacingOccurrences(of: "/", with: "-") + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do throws(UserFileError) {
                try await model.exportPreset(preset, to: url)
                toasts.show("Exported “\(preset.name)”", type: .ok)
            } catch {
                toasts.show("The preset couldn’t be exported", type: .bad, description: error.message, duration: 8)
            }
        }
    }
}

private struct PresetRow: View {
    let preset: RenamePreset
    let rename: (String) -> Void
    let export: () -> Void
    let delete: () -> Void
    @State private var name = ""

    var body: some View {
        HStack {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .onSubmit { rename(name) }
                .accessibilityLabel("Name of preset “\(preset.name)”")
            Text(preset.pipeline.steps.count == 1 ? "1 step" : "\(preset.pipeline.steps.count) steps")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button("Export…", action: export)
            Button(action: delete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Delete this preset")
                .accessibilityLabel("Delete preset “\(preset.name)”")
        }
        .onAppear { name = preset.name }
        .onChange(of: preset.name) { name = preset.name }
    }
}
