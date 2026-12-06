# More steps, case styles, search progress and type filter: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (chosen: the tasks
> share RenameStep, the editor and the preset checks). Steps use checkbox (`- [ ]`) syntax.

**Goal:** the features in the design, test-first, without changing existing steps' behaviour.

**Architecture:** engine types in RenameEngine / DuplicateEngine (pure, tested), thin SwiftUI
editors on top. Random values come from a seed in `RenameContext`, mixed with the file path and
step id, so previews are stable.

**Tech stack:** Swift 6, SwiftUI, XCTest. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-06-more-steps-and-duplicate-filters-design.md`

## Global constraints

- Saved settings and presets from 0.1.0 still decode (new enum cases only; no renamed cases).
- Every new numeric option has a `StepLimits` range used by the editor and `PresetCodec.problem`.
- Engines never import SwiftUI/AppKit; UI text in English; VoiceOver labels on controls.
- Untrusted names are only data: no format string from a preset reaches `DateFormatter` unchecked
  (same check as the template's date formats).

## Review focus

1. Random values identical between two previews with the same seed, different with another seed.
2. Truncate/pad on names with emoji and combining characters (count Characters, not scalars).
3. Date step on a file without that date: unchanged + warning, never "nil" in a name.
4. Type filter with no kind chosen means "all", never "nothing".
5. Progress never goes backwards or past 100% when stages are skipped (images or names off).

---

### Task 1: Case styles

**Files:** `Sources/RenameEngine/RenameStep.swift`, `TextOperations.swift`, `Pipeline.swift`,
`RenameContext.swift`; test `Tests/RenameEngineTests/CaseStyleTests.swift`.

- `CaseStyle` gains `camel, pascal, snake, kebab, screamingSnake, smartTitle, firstLetter, random`
  (labels: camelCase, PascalCase, snake_case, kebab-case, SCREAMING_SNAKE_CASE, Smart Title Case,
  First letter capital, rAnDoM cAsE).
- Words for code styles: split on anything not a letter or digit and at lower→upper boundaries
  ("myFile name-2" → my, File, name, 2).
- `RenameContext.seed: UInt64` (default random), `.random` case picks per letter from a generator
  seeded by (seed, item path, step id).
- [ ] Tests: each style on "the lord of the RINGS-in NASA_file2"; random stable per seed.
- [ ] Implement, run `swift test --filter CaseStyleTests`, commit.

### Task 2: New steps in the engine

**Files:** `RenameStep.swift` (kinds, titles, limits), new `Sources/RenameEngine/InsertValue.swift`,
`TextOperations.swift`, `Pipeline.swift`, `Preset.swift`; tests `InsertValueTests.swift`,
`PipelineTests.swift`, `PresetTests.swift`.

- `Kind.insertValue(InsertValue, at: InsertPosition)`; `InsertValue` = `.date(DateSource, format:)`,
  `.folders(levels:separator:)`, `.random(RandomCharacters, length:)`, `.guid(short:uppercase:)`,
  `.info(FileInfo)`. `DateSource` = created, modified, exifTaken, now. `RandomCharacters` = digits,
  letters, alphanumeric. `FileInfo` = size, dimensions, cameraModel, kind.
- `Kind.padNumbers(width:)`, `.removeKind(CharacterKind)` (digits, punctuation, symbols, emoji,
  whitespace, allButLettersDigitsSpaces), `.changeExtension(to:)`, `.truncate(length:)`.
- `StepLimits`: `folderLevels 1...5`, `randomLength 1...32`, `truncate 1...255`, `padding` reused.
- Missing value (no EXIF, no image size) → text unchanged + warning naming the file's missing value.
- `changeExtension` sets `parts.ext` whatever the target.
- [ ] Tests per value and step, preset refusal of out-of-range options and bad date formats.
- [ ] Implement, run the RenameEngine tests, commit.

### Task 3: Step editor

**Files:** `Sources/Renamer/Renamer/StepEditor.swift`, `RenamerModel.swift`.

- Catalog: "Insert" group (Date, Folder Name, Random, GUID, File Info); Text group adds Pad Numbers,
  Remove by Kind, Change Extension, Truncate.
- Editors for each; date format picker with presets + custom field, checked live.
- `RenamerModel.seed` kept per session, passed into the context; `newRandomValues()` re-rolls; a
  "New Random Values" button shows in editors of steps that use randomness.
- [ ] Build, run the app on the sample folder, check each step's preview; commit.

### Task 4: File kinds and the type filter

**Files:** new `Sources/DuplicateEngine/FileKind.swift`, `DuplicateScan.swift` (options + filter
while collecting), `DuplicatesModel.swift`, `DuplicatesView.swift`; tests `FileKindTests.swift`,
`DuplicateScanTests.swift`, `DuplicatesModelTests.swift`.

- `FileKind`: image, video, audio, document, archive, other; `FileKind.of(_ item: FileItem)` by
  content type, then extension.
- `DuplicateScanOptions.kinds: Set<FileKind>` and `extensions: [String]` (empty = all; decoded with
  defaults); the scan drops other files before hashing.
- `DuplicatesModel.kindFilter: Set<FileKind>` (empty = all) filters shown groups.
- [ ] Tests, implement, commit.

### Task 5: One progress bar

**Files:** new `Sources/Renamer/Duplicates/ScanProgress.swift`, `DuplicatesModel.swift`,
`DuplicatesView.swift`; test `ScanProgressTests.swift`.

- `ScanProgress(stages:)` from the options (collecting, hashing if exact, images if similar
  images, names if similar names, grouping); `fraction` overall (weights: collecting 0.05,
  hashing 0.6, images 0.2, names 0.1, grouping 0.05, renormalised), never decreasing;
  `stageLabel` "2 of 4: Comparing contents"; `remaining` from elapsed time once over 5 %.
- [ ] Tests, implement, commit.

### Task 6: Docs, sample files, review

- README (steps, case styles, filter, progress), CHANGELOG, sample files for the new steps, a
  screenshot; `/code-review high`; fix; full suite; merge.
