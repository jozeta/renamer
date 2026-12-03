# Phase 5: Advanced Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Find visually similar images (aHash, dHash, pHash), save and share rename pipelines as
presets (JSON import and export, validated), export duplicate results as CSV or JSON, and prove
the app holds up on 100,000 files.

**Architecture:** FileCore gains a downsampled grayscale reader for images (ImageIO thumbnails, no
full decode), a perceptual-hash entry in the existing SQLite cache, and a writer for exports.
DuplicateEngine gains the three perceptual hashes (pure functions over 32×32 grayscale pixels, DCT
via Accelerate), a BK-tree, a `VisualMatcher` stage in `DuplicateScan`, and `DuplicateReport`
(CSV/JSON). RenameEngine gains `RenamePreset` and `PresetCodec` (decode validates everything).
The app adds the image options, a Presets menu, an Export menu, and nothing else.

**Tech Stack:** Swift 6, ImageIO (`CGImageSourceCreateThumbnailAtIndex`), CoreGraphics, Accelerate
(`vDSP` DCT), SQLite (existing cache), SwiftUI, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-03-renamer-design.md` (§6.3 step 4 and scoring, §6.5
Duplicates export, §8 phase 5, §10 decisions 3 and 4).

## Global Constraints

- Only identical full hashes score 100. Visually similar scores are capped at 99, carry their evidence (which hash, how many of 64 bits differ, both resolutions) and are never called a probability. Nothing is auto-selected in visually similar groups.
- Cloud placeholders are never downloaded: no pixel reading or perceptual hashing for them (counted in the existing "not on this Mac" note).
- Image decoding, hashing and export writing run off the main actor, cancellable, with progress; concurrency is the existing setting.
- Imported presets are untrusted: size-limited, every field validated, regexes compiled before use, shown as plain text, step ids regenerated. Never `eval`-style execution.
- File names in reports are untrusted: CSV cells are quoted per RFC 4180 and cells starting with `=`, `+`, `-`, `@`, tab or carriage return get a leading `'` so spreadsheets don't run them as formulas.
- No network requests. Tests use generated images and folders in temporary directories only.
- No placeholder controls: every new menu item works when it appears.

## Review Focus

1. A rotated photo (EXIF orientation 6) and its upright copy must hash alike: thumbnails are created with the transform applied — Task 1.
2. A damaged or non-image file with an image extension must become a per-file issue, not a crash or a silent skip — Tasks 1 and 3.
3. Two identical images (already in an identical group) must not show up again as a visually similar group — Task 3.
4. A preset file with a 50 MB string, 10,000 steps, an invalid regex or a newer format version is refused with a clear reason and changes nothing — Task 4.
5. A file named `=HYPERLINK("http://x","y").jpg` exported to CSV must come out as text — Task 5.

---

### Task 1: Grayscale pixels and perceptual hashes

**Files:** Create `Sources/FileCore/ImagePixels.swift`, `Sources/DuplicateEngine/PerceptualHash.swift`;
Tests `Tests/FileCoreTests/ImagePixelsTests.swift`, `Tests/DuplicateEngineTests/PerceptualHashTests.swift`

**Interfaces:**
- Produces: `ImagePixels.grayscale(_ url: URL, side: Int) throws(ImagePixelsError) -> [Float]` (side×side,
  0…1, row-major; orientation applied; thumbnail at most 256 px from ImageIO, then drawn into a
  `side`×`side` DeviceGray context). `ImagePixelsError: unreadable(URL), notAnImage(URL)`.
- Produces (as built): `PerceptualHash.hash(_ pixels: [Float], _ algorithm: PerceptualAlgorithm) -> UInt64`
  and `PerceptualHash.distance(_ a: UInt64, _ b: UInt64) -> Int` (popcount of xor).
  `PerceptualAlgorithm: String, Codable, CaseIterable { dct, difference, average }`, default `dct`,
  with `side` (the input size: 32 for the DCT, top-left 8×8 of a 2-D DCT-II without the DC term,
  bits above the median; 9 for difference, 9×8 rows; 8 for average) and `title` (pHash, dHash, aHash).
- [ ] **Step 1: Failing tests:** a generated 400×300 PNG and a 100×75 resize of it differ by ≤ 4 bits
  in every hash; a JPEG at quality 0.5 of it ≤ 6; a different generated image (other shapes) ≥ 20 in
  `dct`; an image with EXIF orientation 6 and its upright rotation ≤ 4; a text file named `x.jpg`
  throws `.notAnImage`; `distance(0, .max) == 64`; a flat gray image doesn't crash (median ties).
- [ ] **Steps 2–4:** fail, implement, pass. **Step 5:** commit `Add perceptual image hashes`.

### Task 2: BK-tree and the perceptual cache

**Files:** Create `Sources/DuplicateEngine/BKTree.swift`; Modify `Sources/FileCore/HashCache.swift`;
Tests `Tests/DuplicateEngineTests/BKTreeTests.swift`, `Tests/FileCoreTests/HashCacheTests.swift`

**Interfaces:**
- Produces: `struct BKTree<Value>` with `insert(_ hash: UInt64, _ value: Value)` and
  `within(_ distance: Int, of hash: UInt64) -> [(value: Value, distance: Int)]`.
- Produces on `HashCache`: `perceptual(_ item: FileItem, algorithm: PerceptualKey) -> UInt64?` and
  `storePerceptual(_ item: FileItem, algorithm: PerceptualKey, hash: UInt64)`; same validity rules as
  content hashes (volume, file id, size, date); stored in the existing table under the algorithm
  text `p-<name>-v1`. `PerceptualKey` is a `String` raw value so FileCore needn't import DuplicateEngine.
- [ ] **Step 1: Failing tests:** BK-tree over 2,000 random hashes returns exactly what a linear scan
  returns for distances 0, 5 and 12; a cached perceptual hash comes back, and is gone after the file
  is modified; `removeMissing` drops it with the file.
- [ ] **Steps 2–4**, **Step 5:** commit `Add a BK-tree and cache perceptual hashes`.

### Task 3: Visually similar groups in the scan

**Files:** Create `Sources/DuplicateEngine/VisualMatcher.swift`; Modify `DuplicateScan.swift`,
`ScoringConfiguration.swift`, `Grouping.swift`; Test `Tests/DuplicateEngineTests/VisualMatcherTests.swift`

**Interfaces:**
- `DuplicateScanOptions.findSimilarImages = true`, `.imageAlgorithm: PerceptualAlgorithm = .dct`,
  `ScoringConfiguration.imageDistance = 8` (max bits, clamped 0…20), `.visualBase = 92`.
- `ScanStage.comparingImages` ("Comparing images"), progress events as for hashing.
- `VisualMatcher(algorithm:cache:concurrency:reader:).pairs(_ files: [FileItem], progress:) async throws -> (pairs: [PairScore], issues: [ScanIssue])`.
  Only images (`contentType` conforms to `.image`), not cloud placeholders, not empty.
- Score: `visualBase - distance`, plus the name and metadata points of `MatchScorer` scaled into
  what's left below 99, capped at 99. Evidence first line: "Image content (pHash): 3 of 64 bits
  differ"; then "Resolution: 4032×3024 vs 1600×1200" when they differ; then name/metadata evidence.
- `Grouping.groups(_ pairs:, kind:, items:, identical:)` replaces `likelyRelated` (which stays as a
  wrapper). Pairs inside one identical group are dropped; a pair that is visually similar is not
  also scored as likely related.
- [ ] **Step 1: Failing tests:** a folder of generated images (one image, its resize, its JPEG, an
  exact copy, an unrelated image, a damaged `.png`) gives one visually similar group of the resize
  and JPEG with the original (the exact copy only in the identical group), score ≤ 99 with the image
  evidence first; the damaged file is a `ScanIssue`; a cloud placeholder item is never read (counting
  reader); `findSimilarImages = false` runs no image stage; a second scan reads no pixels (cache).
- [ ] **Steps 2–4**, **Step 5:** commit `Find visually similar images`.
- [ ] **Step 6 (app):** Settings → Duplicates: "Similar images" toggle, algorithm picker (pHash
  default, dHash, aHash, labelled), "Bits that may differ" stepper; the setup's Comparing section
  shows the line; the results filter gets "Visually Similar". Build, lint, check in the app with
  generated images; commit `Show visually similar images`.

### Task 4: Rename presets

**Files:** Create `Sources/RenameEngine/Preset.swift`, `Sources/Renamer/Renamer/PresetsMenu.swift`;
Create `Sources/FileCore/FileExport.swift` (shared with Task 5); Modify `AppSettings.swift`,
`PipelineEditor.swift`; Tests `Tests/RenameEngineTests/PresetTests.swift`, `Tests/RenamerTests/PresetsModelTests.swift`

**Interfaces:**
- `RenamePreset: Codable, Equatable, Identifiable { id: UUID, name: String, pipeline: Pipeline }`.
- `PresetCodec.encode(_ preset:) -> Data` (pretty, sorted keys, `{"format":"renamer-preset","version":1,...}`)
  and `PresetCodec.decode(_ data: Data) throws(PresetError) -> RenamePreset`. Limits: 1 MiB, 100
  steps, 1,000 characters per string, name 1…100 characters after trimming, numbers in the editor's
  ranges, every regex compiles; new ids for the preset and every step. `PresetError` cases each with
  a user-facing `message` ("This preset was made by a newer version of renamer.", "Step 3: the
  regular expression can't be used: …").
- `FileExport.write(_ data: Data, to url: URL) throws` in FileCore (atomic, refuses protected paths).
- AppSettings `presets: [RenamePreset]`, stored as JSON, decoded through `PresetCodec` rules on load
  (bad entries dropped).
- App: a Presets menu above the steps: the saved presets (applying one replaces the steps; if the
  current steps aren't saved as a preset, a confirmation first), Save as Preset…, Rename…, Delete,
  Import… (NSOpenPanel, `.json`), Export… (NSSavePanel). Errors as toasts with the codec's message.
- [ ] **Step 1: Failing tests:** encode then decode gives the same pipeline with new ids; each limit
  above is refused with its message (oversized data, 101 steps, a 1,001-character string, an
  invalid regex, version 2, wrong format, not JSON); a preset with unknown extra keys still loads;
  the model saves, applies, renames, deletes and persists presets.
- [ ] **Steps 2–4**, **Step 5:** commit `Save, import and export rename presets`.

### Task 5: Duplicate reports

**Files:** Create `Sources/DuplicateEngine/DuplicateReport.swift`; Modify `DuplicatesView.swift`
(Export menu in the results toolbar), `RenamerApp.swift` (File → Export Duplicates…);
Test `Tests/DuplicateEngineTests/DuplicateReportTests.swift`

**Interfaces:**
- `DuplicateReport(groups: [DuplicateGroup], chosen: Set<URL>, keepers: [UUID: URL])` with
  `csv() -> String` and `json() -> Data`. CSV columns: group, kind, score, explanation, path, name,
  size, modified, created, hash, keep, chosen. Dates ISO 8601 UTC. JSON: `{format, version, created,
  groups: [{id, kind, score, evidence, files: [{path, size, modified, created, hash, keep, chosen}]}]}`.
- Exports the groups shown (current filter and minimum score); written with `FileExport.write`.
- [ ] **Step 1: Failing tests:** a name with a comma, a quote and a newline round-trips through a
  CSV parser in the test; `=HYPERLINK(...)`, `+1`, `-2`, `@x` cells start with `'`; JSON decodes
  with `JSONSerialization` and has every group and file; chosen and keep columns match the inputs.
- [ ] **Steps 2–4**, **Step 5:** commit `Export duplicate reports as CSV and JSON`; check in the app.

### Task 6: Performance pass on 100,000 files

**Files:** Create `Tests/PerformanceTests/LargeCollectionTests.swift` (new test target, runs only
with `RENAMER_PERF=1`), `docs/performance.md`; Modify whatever the measurements show is slow.

- [ ] **Step 1:** Generator: 100,000 files in a temporary folder (1,000 folders; names from series,
  copies, Swedish and NFD names; sizes 0…64 KiB, with 2 % identical copies), made in under a minute.
- [ ] **Step 2:** Measure and record: scan with metadata, preview of a 5-step pipeline plus
  validation, a duplicate scan (exact + names; images off), blocking pair count, peak memory.
  Budgets: scan ≤ 15 s, preview ≤ 3 s, duplicate scan ≤ 60 s on this Mac; no block warning storm.
- [ ] **Step 3:** Profile anything over budget (Instruments or timers), fix it test-first, measure
  again; record before/after in `docs/performance.md`.
- [ ] **Step 4:** Check the app with the generated folder (in a folder the app may use, deleted
  afterwards): the list scrolls, the preview stays responsive, Cancel works during a scan.
- [ ] **Step 5:** commit `Measure and speed up large collections`.

### Task 7: Docs

- [ ] README: how-tos for similar images, presets and reports; settings rows for the new options;
  screenshots (visually similar group, Presets menu, Export) in the grid, light and dark; roadmap
  phase 5 done; performance numbers linked.
- [ ] CHANGELOG under Unreleased; CLAUDE.md layout and phase 5 gotchas; standards check
  (`bash ~/Desktop/code/tools/check-all.sh --repo .`); commit `Document phase 5`.
