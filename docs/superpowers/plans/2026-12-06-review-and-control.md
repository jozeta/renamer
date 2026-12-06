# Review and Control Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Quick Look, library and no-Trash guards, collision fixes, folder locks and "between folders", a "not duplicates" list, per-step conditions, richer numbering and a compare sheet.

**Architecture:** Engine behaviour (numbering, conditions, collisions, locks in selection, between-folders and ignore filters, Trash availability) goes in RenameEngine / DuplicateEngine / FileCore as pure, tested functions; the app wires them into the existing models and views. Results filters never need a new search.

**Tech Stack:** Swift 6, SwiftUI + AppKit (Quick Look via `QLPreviewPanel`, thumbnails via `QLThumbnailGenerator`, images via ImageIO), XCTest, SwiftPM.

**Spec:** `docs/superpowers/specs/2026-12-06-review-and-control-design.md` (sections 2 and 6 decide; section 6 overrides section 2 where they differ).

## Global Constraints

- Engines never import SwiftUI or AppKit; the app touches files only through FileCore.
- Every new setting decodes from older saved data with defaults (`decode(_:or:)` pattern).
- New step values are inside `StepLimits` and checked by `PresetCodec.problem(with:)`.
- Nothing is renamed or removed without the preview/summary; the executor renames exactly the confirmed plan.
- Cloud placeholders are never downloaded (no Quick Look, thumbnail or image decode for them).
- Main thread stays free: Trash checks, image decoding, ignore-list loading run off the main actor.
- Test-first for every engine change; `swift test` and `swiftlint` green before each commit.
- UI strings in English; README, CHANGELOG "Unreleased" and `scripts/make-test-files.swift` updated.

## Review Focus

1. Collision fix where `name (2)` is itself taken by an existing file → must skip to `(3)`. (Task 5 test `testDistinguisherSkipsTakenNames`.)
2. Case-insensitive volume: `A.jpg` and `a.jpg` collide → fixed, not reported. (Task 5 test `testCaseOnlyCollisionIsResolved`.)
3. Locked file chosen by hand toggle or invert → refused. (Task 6 tests `testInvertNeverSelectsLocked`, Task 7 `testToggleRefusesLockedFile`.)
4. Condition regex that can't compile → the whole preview stops with "Step N: …", like regex steps. (Task 3 test `testBadConditionRegexStopsPreview`.)
5. Damaged or huge `ignored-matches.json` → ignored, app starts, one warning. (Task 9 test `testDamagedIgnoreFileIsIgnored`.)

---

### Task 1: Number styles, repeat and restart

**Files:** Modify `Sources/RenameEngine/Numbering.swift`, `Sources/RenameEngine/RenameStep.swift` (StepLimits), `Sources/RenameEngine/Preset.swift`, `Sources/Renamer/Renamer/StepEditor.swift`. Test: `Tests/RenameEngineTests/NumberingTests.swift` (new).

**Interfaces — Produces:**
- `public enum NumberStyle: String, Codable, Sendable, CaseIterable { case decimal, lowerLetters, upperLetters, lowerRoman, upperRoman, lowerHex, upperHex }`
- `NumberOptions.style: NumberStyle = .decimal`, `repeatEach: Int = 1`, `restartAfter: Int = 0`; custom `init(from:)` with defaults for missing keys.
- `NumberOptions.value(at index: Int) -> Int` (applies repeat and restart) and `NumberOptions.render(at index: Int) -> (text: String, warning: String?)`; `text(at:)` stays and returns `render(at:).text`.
- `StepLimits.repeatEach = 1...1_000`, `StepLimits.restartAfter = 0...100_000`.

- [ ] Step 1: tests — letters `1→a, 26→z, 27→aa, 28→ab, 702→zz, 703→aaa`; upper letters `3→C`; Roman `4→iv, 1994→MCMXCIV` (upper); hex `255→ff`, padded `padding 4 → 00ff`, `-1 → -1` hex as `-1`; repeatEach 2 gives values `1,1,2,2`; restartAfter 3 gives `1,2,3,1,2`; both with start 5 increment 2: repeat 2 restart 2 → `5,5,7,7,5,5`; letters with value 0 → text `0` and a warning; Roman 4000 → `4000` and a warning; decoding `{"start":1,"increment":1,"padding":3,"position":"suffix","separator":"_","resetPerFolder":false}` gives style `.decimal`, repeatEach 1, restartAfter 0.
- [ ] Step 2: run `swift test --filter NumberingTests` → fails (no `style`).
- [ ] Step 3: implement. Index → value: `k = index / repeatEach; if restartAfter > 0 { k %= restartAfter }; value = start + k * increment`. Padding only for decimal and hex.
- [ ] Step 4: pipeline uses `render`; the warning is appended to the proposal's warnings (`PipelineEngine.run`, `.number` case). Add a PipelineTests case: letters style on three files gives `x_a, x_b, x_c`.
- [ ] Step 5: `PresetCodec.problem(with:)` rejects repeatEach/restartAfter outside limits (PresetTests case). Step editor: Style picker, "Repeat each" and "Restart after (0 = never)" steppers in the number step's editor; padding field disabled for letters and Roman.
- [ ] Step 6: `swift test`, `swiftlint`, commit "Number steps: letters, Roman numerals, hex, repeat and restart".

### Task 2: Renumber existing numbers

**Files:** Modify `RenameStep.swift` (Kind, title, StepLimits), `Pipeline.swift` (run), `Preset.swift`, `Sources/Renamer/Renamer/StepEditor.swift` (catalog + editor). Create `Sources/RenameEngine/Renumber.swift`. Test: `Tests/RenameEngineTests/NumberingTests.swift`.

**Interfaces — Produces:**
- `public struct RenumberOptions: Codable, Sendable, Equatable { var block: Int /* 1...6, 0 = last */; var amount: Int }`
- `RenameStep.Kind.renumber(RenumberOptions)`; title "Add \(amount) to number block \(block)" / "…to the last number".
- `public enum Renumber { static func apply(_ options: RenumberOptions, to text: String) -> (text: String, warning: String?) }`
- `StepLimits.renumberBlock = 0...6`, `StepLimits.renumberAmount = -1_000_000...1_000_000`.

- [ ] Step 1: tests — `IMG_0012` block 1 +100 → `IMG_0112`; `a1b2` block 2 +9 → `a1b11`; `x_009` last −10 → unchanged + warning "below zero"; `v2_017` last +1 → `v2_018`; no digits → unchanged, no warning; block 3 when only 2 blocks → unchanged; `0999` +1 → `1000`.
- [ ] Step 2: run, fails. Step 3: implement (digits as ASCII 0–9 runs; width = max(original count, result digits)). Step 4: pipeline case + preset validation + catalog entry "Renumber" in the Numbers group with editor (block picker 1–6/Last, amount field). Step 5: test, lint, commit "Renumber step: add to or subtract from a number already in the name".

### Task 3: Step conditions (engine)

**Files:** Create `Sources/RenameEngine/StepCondition.swift`. Modify `RenameStep.swift` (property, Codable with default nil), `Pipeline.swift`, `RenameContext.swift` (nothing new if counters passed via TokenValues.counter), `Preset.swift`. Test: `Tests/RenameEngineTests/StepConditionTests.swift`.

**Interfaces — Produces:**
- `public struct StepCondition: Codable, Sendable, Equatable { public enum Match: String, Codable, Sendable, CaseIterable { case all, any }; public var match: Match; public var criteria: [Criterion] }`
- `public struct Criterion: Codable, Sendable, Equatable { public enum Test: Codable, Sendable, Equatable { case kind(FileKind), extensions([String]), nameContains(String), nameMatches(String), size(min: Int64?, max: Int64?), isFolder }; public var test: Test; public var negated: Bool }`
- `StepCondition.maxCriteria = 5`; `func matches(_ item: FileItem, regexes: [Int: NSRegularExpression]) -> Bool` (regex keyed by criterion index, compiled once per run; name tests use the item's original full name, case-insensitive for contains; extensions compared lower-cased without dot, multi-part like `tar.gz` by suffix).
- `RenameStep.condition: StepCondition?` (init parameter defaulting nil; decoding missing → nil). `hasSameSteps` compares conditions too.
- Pipeline: a step with a non-matching condition leaves the text unchanged. Counters for a step with a condition: positions among matching items only (global and per folder), computed once per step in `apply`, used by `.number` and by `{counter}` (TokenValues.counter) for that step.
- Empty criteria list = matches everything. Bad regex → `firstProblem` returns "Step N: condition: …".

- [ ] Step 1: tests — kind image only affects `.jpg` of `[a.jpg, b.txt]`; negated extension `txt`; `any` of two extensions; size min 10 max nil; isFolder; nameContains case-insensitive (`IMG` matches `img_1.jpg`); condition evaluated on the original name even after an earlier step renamed it; numbering in a conditional step counts only matching files (`[a.jpg, b.txt, c.jpg]` with number step on images → `a_001.jpg, b.txt, c_002.jpg`); `{counter}` in an Insert step with condition gives 1,2 for the two images; `testBadConditionRegexStopsPreview`; decoding a step JSON without `condition` gives nil; preset validation rejects 6 criteria and a regex over the regex step's length limit.
- [ ] Step 2: run, fails. Step 3: implement. Step 4: run, passes. Step 5: `swift test`, lint, commit "Step conditions: limit a step to files of a kind, extension, name or size".

### Task 4: Step conditions (UI)

**Files:** Create `Sources/Renamer/Renamer/ConditionEditor.swift`. Modify `StepEditor.swift`, `PipelineEditor.swift` (filter icon on rows with a condition, accessibility label "Has a condition").

- [ ] Step 1: `ConditionEditor(condition: Binding<StepCondition?>)`: a "Only for files that…" disclosure; toggle on creates `StepCondition(match: .all, criteria: [])`; rows: test picker (Kind, Extension, Name contains, Name matches, Size, Is a folder), its value field, "not" toggle, remove button; "Add Criterion" disabled at 5; Match picker "all/any of these". Size fields in MB (converted to bytes).
- [ ] Step 2: `RenamerModelTests` case: setting a condition on a step re-runs the preview with the step limited (uses the model's existing preview path).
- [ ] Step 3: build, test, lint, commit "Condition editor under each rename step".

### Task 5: Collision fixes

**Files:** Create `Sources/RenameEngine/Collisions.swift`. Modify `Validation.swift`, `Pipeline.swift` (Pipeline.collisions + Codable defaults + hasSameSteps), `RenameStep.swift` nothing, `Sources/Renamer/Renamer/RenamerModel.swift` (pass `pipeline.collisions` to every `Validator.validate` call), `PipelineEditor.swift` (picker), the preview row (show distinguisher). Test: `Tests/RenameEngineTests/ValidationTests.swift`.

**Interfaces — Produces:**
- `public enum CollisionPolicy: String, Codable, Sendable, CaseIterable { case report, parenthesised, underscore, letter }` with `func distinguish(_ name: String, number: Int, isFolder: Bool, policy extension split) -> String`: `photo.jpg` → `photo (2).jpg` / `photo_2.jpg` / `photo (b).jpg`; folders append at the end.
- `Pipeline.collisions: CollisionPolicy = .report`.
- `RenameProposal.distinguisher: String?` (the added text, e.g. " (2)"), default nil.
- `Validator.validate(_:protected:collisions:folderContents:caseInsensitive:)` with `collisions` defaulting to `.report`. Each round: proposals still `.ok` get their pipeline name back, then within each folder key group the first (input order = sort order) keeps it unless the key is taken by a non-changing name; the rest get 2, 3 … skipping keys taken by existing names, staying names or other targets. Then the round's problem checks run as today.

- [ ] Step 1: tests — `testDistinguisherAddsNumbers` (`[a.jpg→x.jpg, b.jpg→x.jpg, c.jpg→x.jpg]` parenthesised → `x.jpg, x (2).jpg, x (3).jpg`, statuses ok, distinguishers nil/" (2)"/" (3)"); `testDistinguisherSkipsTakenNames` (folder already has `x (2).jpg` → second gets `x (3).jpg`); `testExistingFileForcesDistinguisherOnFirst` (folder has `x.jpg` not in the batch → `x (2).jpg`); `testCaseOnlyCollisionIsResolved` (case-insensitive, `A.jpg` and `a.jpg` targets); underscore and letter styles; folder gets ` (2)` at the end; `.report` keeps today's error "Same new name as …"; a protected rejection that frees nothing still leaves others consistent (re-run after rejection keeps names unique); Pipeline JSON without `collisions` decodes `.report`.
- [ ] Step 2: run, fails. Step 3: implement. Step 4: passes.
- [ ] Step 5: app — picker "If names collide:" (Show as a problem / Add (2) / Add _2 / Add (b)) under the step list; `RenamerModel` passes the policy in the preview and in `plan(selectedOnly:)`; preview new-name cell shows the distinguisher in a different colour with a tooltip "Same name as another file; added “ (2)”". RenamerModelTests: with policy on, a selected-only plan of one colliding row gets the fixed name.
- [ ] Step 6: test, lint, commit "Fix name collisions automatically with (2), _2 or (b), shown in the preview".

### Task 6: Locks in selection and more sealed packages

**Files:** Modify `Sources/FileCore/ProtectedPaths.swift`, `Sources/DuplicateEngine/Selection.swift`. Tests: `ProtectedPathsTests`, `SelectionTests`.

**Interfaces — Produces:**
- `sealedPackageExtensions` adds `"lrdata", "lrlibrary", "cocatalog", "cosessiondb"`.
- `Selection.keeper(in:rules:locked:)`, `toRemove(in:rules:locked:)`, `inverted(_:in:rules:locked:)` with `locked: (URL) -> Bool = { _ in false }`. Keeper candidates = locked files if any, else all. `toRemove` and `inverted` never include locked files; if every file is locked, both are empty.

- [ ] Step 1: tests — file inside `Catalog.lrlibrary/x.jpg` and `Previews.lrdata/a` denied; `x.lrcat` itself not denied; `testKeeperPrefersLocked`; `testToRemoveSkipsLocked`; `testAllLockedChoosesNothing`; `testInvertNeverSelectsLocked`.
- [ ] Step 2: fail → implement → pass. Step 3: lint, commit "Never select locked files; seal Lightroom and Capture One catalogues".

### Task 7: Folder locks, between folders, lock badges (app + engine filter)

**Files:** Create `Sources/DuplicateEngine/FolderScope.swift`. Modify `DuplicatesModel.swift`, `DuplicatesView.swift` (setup list lock toggle, "Only matches between folders" switch in the summary bar when ≥2 folders), `DuplicateGroupRow.swift` / `ComparisonView.swift` (lock badge, disabled toggle with tooltip), `SelectionBar.swift` unchanged. Tests: `Tests/DuplicateEngineTests/FolderScopeTests.swift`, `DuplicatesModelTests`.

**Interfaces — Produces:**
- `public struct FolderScope: Sendable { public init(roots: [URL]); public func root(of url: URL) -> URL? /* deepest containing root */; public func betweenFolders(_ groups: [DuplicateGroup]) -> [DuplicateGroup] }` — identical/empty groups kept only if files span ≥2 roots; heuristic groups re-split via `Grouping.groups` with within-root pairs removed (keeping the group's kind).
- Model: `lockedFolders: Set<URL>`, `func setLocked(_ folder: URL, _ locked: Bool)` (locking removes its files from `selected`), `betweenFolders: Bool` (results filter, applied off the main thread together with the kind filter), `func isLocked(_ url: URL) -> Bool` (locked folder or `settings.protectedPaths.isProtected`), `func lockReason(_ url: URL) -> String?`; `toggle(_:)` ignores locked files; every `Selection` call passes `locked: isLocked`.

- [ ] Step 1: tests — FolderScope: nested roots (`/a` and `/a/b`) → file in `/a/b/x` belongs to `/a/b`; identical group in one root dropped; identical group across roots kept whole; likely-related chain A1–A2–B1 keeps only the A–B pairs. Model: `testLockingFolderDeselectsItsFiles`, `testToggleRefusesLockedFile`, `testRulesNeverChooseProtectedFile` (a file in a `.photoslibrary`), `testBetweenFoldersNeedsNoNewSearch` (toggle changes `visibleGroups` without a scan).
- [ ] Step 2: fail → implement → pass. Step 3: UI: lock toggle per folder row (`lock` / `lock.open` symbol, label "Keep everything in \(name)"); lock badge `lock.fill` with `.help(reason)`; in between-folders mode the Folder column shows "\(root name) ▸ relative path". Step 4: test, lint, commit "Lock folders so nothing in them is removed; show only matches between folders".

### Task 8: No-Trash volume guard

**Files:** Modify `Sources/FileCore/FileOperations.swift`; `Sources/Renamer/Duplicates/DuplicatesModel.swift` (`removalPlan()` gains `noTrash: [FileItem]`), `RemovalConfirmation.swift`. Tests: `TrashOperationsTests`, `RemovalModelTests`.

**Interfaces — Produces:**
- `FileOperations.hasTrash(for url: URL) -> Bool` (`FileManager.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)` succeeds), and `static func volumesWithoutTrash(_ urls: [URL], check: (URL) -> Bool) -> Set<URL>` returning the volume root URLs (`.volumeURLKey`), checked once per volume.
- `RemovalPlan.noTrash: [FileItem]` filled off the main actor; with injected check in tests.

- [ ] Step 1: tests — `hasTrash` true for a temp folder on the boot volume; `volumesWithoutTrash` calls the check once per volume for 3 files on one volume; RemovalModelTests: injected check false → `plan.noTrash` holds the files and Move to Trash's plan excludes them (they're listed as skipped with "This drive has no Trash").
- [ ] Step 2: fail → implement → pass. Step 3: banner in RemovalConfirmation (spec text verbatim): "This drive has no Trash. These files can only be deleted permanently and can't be restored from History." Step 4: commit "Warn before removal when a drive has no Trash".

### Task 9: "Not duplicates" list

**Files:** Create `Sources/DuplicateEngine/IgnoredMatches.swift`, `Sources/FileCore/IgnoredMatchesStore.swift`. Modify `DuplicatesModel.swift`, `ComparisonView.swift` (buttons), `DuplicatesView.swift` (summary line), `Sources/Renamer/Settings/DuplicatesSettings.swift` (list), `Workspace.swift` (store location). Tests: `Tests/DuplicateEngineTests/IgnoredMatchesTests.swift`, `Tests/FileCoreTests/IgnoredMatchesStoreTests.swift`, `DuplicatesModelTests`.

**Interfaces — Produces:**
- `public struct IgnoredPair: Codable, Hashable, Sendable { public let first: String; public let second: String; public init(_ a: String, _ b: String) /* sorted */ }`
- `public struct IgnoredMatches: Codable, Sendable, Equatable { public private(set) var pairs: [IgnoredPair]; public static let limit = 50_000; mutating func add(_ new: [IgnoredPair]) /* dedupe, drop oldest past limit */; mutating func remove(_ pairs: Set<IgnoredPair>); func apply(to groups: [DuplicateGroup]) -> (groups: [DuplicateGroup], hidden: Int); static func pairs(dismissingGroup: DuplicateGroup) -> [IgnoredPair]; static func pairs(dismissing file: URL, in group: DuplicateGroup) -> [IgnoredPair] }` — apply: identical/empty groups split by components over all file pairs minus ignored; heuristic groups re-split via `Grouping.groups` with ignored pairs removed; `hidden` = groups removed or changed.
- `public struct IgnoredMatchesStore: Sendable { init(url: URL); func load() -> (IgnoredMatches, warning: String?); func save(_:) throws }` — refuses files over 16 MB or that fail to decode (returns empty + warning).
- Model: `ignored: IgnoredMatches`, `func dismiss(_ group: DuplicateGroup)`, `func dismiss(_ file: URL, in group: DuplicateGroup)`, `hiddenByIgnore: Int`; applied as a results filter (no new search), saved off the main actor.

- [ ] Step 1: tests — pair order independent; limit drops oldest; dismissing an identical 2-file group hides it (hidden 1); dismissing one file of a 3-file identical group leaves a 2-file group; heuristic chain split; store round-trip; `testDamagedIgnoreFileIsIgnored`; model: dismissed group disappears from `visibleGroups` and its selected files leave the selection.
- [ ] Step 2: fail → implement → pass. Step 3: UI: "Not Duplicates" button in the comparison header; per-file context-menu "Not a Duplicate of the Others"; summary "\(n) groups hidden: marked as not duplicates"; Settings → Duplicates "Not duplicates" list (two columns, Remove, Remove All). Step 4: commit "Mark matches as not duplicates so they stay hidden".

### Task 10: Quick Look

**Files:** Create `Sources/Renamer/Files/QuickLook.swift`. Modify `FileListView.swift`, the rename preview table, `ComparisonView.swift`.

**Interfaces — Produces:** `struct QuickLookResponder: NSViewRepresentable` (an `NSView` subclass accepting first responder that controls `QLPreviewPanel` for `urls: [URL]`), and `extension View { func quickLook(_ urls: @escaping () -> [URL]) -> some View }` adding Space (`.onKeyPress(.space)`) and the context-menu item "Quick Look"; `QuickLook.previewable(_ items: [FileItem]) -> [URL]` drops placeholders (unit-tested in FileListModelTests).

- [ ] Step 1: test `previewable` drops placeholders. Step 2: implement and wire in the three tables. Step 3: manual check in the app (Space on a selected row opens the panel, arrows move). Step 4: commit "Quick Look with Space in the file list, preview and duplicate groups".

### Task 11: Compare sheet

**Files:** Create `Sources/Renamer/Duplicates/CompareSheet.swift`, `Sources/Renamer/Duplicates/CompareDetails.swift`. Modify `ComparisonView.swift` (Compare button), `DuplicatesModel.swift` (`compareGroup` state). Test: `Tests/RenamerTests/CompareDetailsTests.swift`.

**Interfaces — Produces:**
- `struct CompareDetails { struct Row: Identifiable { let id: String /* label */; let values: [String]; var differs: Bool { Set(values).count > 1 } }; static func rows(_ files: [FileItem], metadata: [URL: ImageMetadata?]) -> [Row] }` rows: Size, Dimensions, Created, Modified, Captured, Camera, Lens (when ImageMetadata has it), Folder; "—" for missing.
- `CompareDetails.files(for group:, selected rows: Set<URL>, keeper: URL?) -> [FileItem]` — chosen rows if 2–4 are chosen, else the first four with the keeper first.
- Sheet: columns with image (ImageIO thumbnail at the sheet's pixel size, off main actor; `QLThumbnailGenerator` for non-images; placeholder text for cloud files), shared `zoom: CGFloat` and `offset: CGSize` (Fit / 100% / + / −, drag pans all), remove toggle and lock per column, "Show only differences" (on by default), Done.

- [ ] Step 1: tests for `rows` (differs flags, dashes) and `files(for:)` (keeper first, max 4, chosen rows). Step 2: implement. Step 3: manual check. Step 4: commit "Compare sheet: files side by side with shared zoom and the details that differ".

### Task 12: Docs, samples, review, merge

- [ ] README (How-to sections for each feature, Settings entries, "What's new"), CHANGELOG Unreleased, CLAUDE.md gotchas learned, sample files: `1 Rename/Collisions/` (files that collide after a case change), `1 Rename/Numbering and conditions/` (mixed jpg/txt/numbered names), `2 Duplicates/Backup vs working/` (two folders sharing copies, one inside a fake `Catalog.lrlibrary`).
- [ ] `/code-review high` on the branch, fix findings test-first, full `swift test`, `swiftlint`, merge to `main` locally, rebuild `scripts/build-app.sh --native`, open the app.
