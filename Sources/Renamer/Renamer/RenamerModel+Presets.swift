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

    /// Saves the current steps. A preset with the same name (in any case) is replaced. Nil when
    /// the name is empty or too long.
    @discardableResult
    func savePreset(named name: String) -> RenamePreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...PresetCodec.maximumName).contains(trimmed.count) else { return nil }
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

    func exportPreset(_ preset: RenamePreset, to url: URL) throws(UserFileError) {
        try UserFiles.write(PresetCodec.encode(preset), to: url, protected: settings.protectedPaths)
    }

    /// Reads, checks and adds a preset file. Its name gets a number when it is taken already.
    @discardableResult
    func importPreset(from url: URL) throws(PresetImportError) -> RenamePreset {
        let data: Data
        do {
            data = try UserFiles.read(url, maximumSize: PresetCodec.maximumSize)
        } catch {
            throw PresetImportError(message: error == .tooLarge ? PresetError.tooLarge.message : error.message)
        }
        var preset: RenamePreset
        do {
            preset = try PresetCodec.decode(data)
        } catch {
            throw PresetImportError(message: error.message)
        }
        preset.name = freeName(for: preset.name)
        settings.presets.append(preset)
        return preset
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
