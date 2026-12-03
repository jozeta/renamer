import Foundation
import FileCore
import RenameEngine

/// Why a preset file couldn't be imported, in words for the user.
struct PresetImportError: Error {
    let message: String
}

extension RenamerModel {
    var presets: [RenamePreset] { settings.presets }

    /// The current steps are one of the saved presets (so applying another loses nothing).
    var isSavedAsPreset: Bool { presets.contains { $0.pipeline.hasSameSteps(as: pipeline) } }

    /// Why the current steps can't be saved as a preset: they would fail the checks a stored or
    /// imported preset goes through (an invalid regular expression, a text that is too long), or nil.
    var presetProblem: String? {
        PresetCodec.problem(in: RenamePreset(name: "Preset", pipeline: pipeline))?.message
    }

    /// Saves the current steps. A preset with the same name (in any case) is replaced. Nil when
    /// the name is empty or too long, or the steps have a `presetProblem`.
    @discardableResult
    func savePreset(named name: String) -> RenamePreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...PresetCodec.maximumName).contains(trimmed.count), presetProblem == nil else { return nil }
        var all = settings.presets
        if let index = all.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            all[index].name = trimmed
            all[index].pipeline = pipeline
            settings.presets = all
            return all[index]
        }
        let preset = RenamePreset(name: trimmed, pipeline: pipeline)
        settings.presets.append(preset)
        return preset
    }

    /// Replaces the steps with copies of the preset's, so editing them never changes the preset.
    func apply(_ preset: RenamePreset) {
        var copy = preset.pipeline
        for index in copy.steps.indices { copy.steps[index].id = UUID() }
        pipeline = copy
    }

    func renamePreset(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...PresetCodec.maximumName).contains(trimmed.count),
              let index = settings.presets.firstIndex(where: { $0.id == id }) else { return }
        settings.presets[index].name = trimmed
    }

    func deletePreset(_ id: UUID) {
        settings.presets.removeAll { $0.id == id }
    }

    /// Writes the preset file off the main actor (the folder may be on a slow volume).
    func exportPreset(_ preset: RenamePreset, to url: URL) async throws(UserFileError) {
        let protected = settings.protectedPaths
        try await Task.detached(priority: .userInitiated) { () -> Result<Void, UserFileError> in
            Result { () throws(UserFileError) in try UserFiles.write(PresetCodec.encode(preset), to: url, protected: protected) }
        }.value.get()
    }

    /// Reads and checks a preset file off the main actor, then adds it. Its name gets a number when it
    /// is taken already.
    @discardableResult
    func importPreset(from url: URL) async throws(PresetImportError) -> RenamePreset {
        var preset = try await Task.detached(priority: .userInitiated) { () -> Result<RenamePreset, PresetImportError> in
            Self.readPreset(url)
        }.value.get()
        preset.name = freeName(for: preset.name)
        settings.presets.append(preset)
        return preset
    }

    private nonisolated static func readPreset(_ url: URL) -> Result<RenamePreset, PresetImportError> {
        let data: Data
        do {
            data = try UserFiles.read(url, maximumSize: PresetCodec.maximumSize)
        } catch {
            return .failure(PresetImportError(message: error == .tooLarge ? PresetError.tooLarge.message : error.message))
        }
        do {
            return .success(try PresetCodec.decode(data))
        } catch {
            return .failure(PresetImportError(message: error.message))
        }
    }

    /// "Tidy", or "Tidy 2", "Tidy 3" … when that name is taken.
    private func freeName(for name: String) -> String {
        let taken = Set(settings.presets.map { $0.name.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        var number = 2
        while true {
            let suffix = " \(number)"
            let candidate = String(name.prefix(PresetCodec.maximumName - suffix.count)) + suffix
            if !taken.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }
}
