# Phase 2 – Renamer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A tested rename engine (steps, tokens, regex, numbering, validation, two-phase execution
with journal, rollback, crash recovery, undo) and the Renamer UI on top of the Phase 1 file list:
pipeline editor, live preview with highlighted changes, confirmation, and a History section.

**Architecture:** Two new UI-free targets. `RenameEngine` (depends on FileCore) turns a `Pipeline`
and `[FileItem]` into `[RenameProposal]` (pure, deterministic given a `RenameContext`) and builds a
`RenamePlan`. `History` (depends on FileCore) owns the journal format, the `HistoryStore`, the
executor that runs a plan through `FileOperations`-style moves with journaling, undo and recovery.
The app adds `RenamerModel` (preview off the main actor, debounced) and views.

**Tech Stack:** Swift 6, Foundation (`NSRegularExpression`, `DateFormatter`, `CollectionDifference`),
FileCore, SwiftUI/AppKit, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-03-renamer-design.md` (6.2, 6.4, 6.5 Renamer + History,
10.1, 10.5, 10.6).

## Global Constraints

- Everything in Phase 1's Global Constraints still holds.
- `RenameEngine` and `History` import no SwiftUI/AppKit.
- Never overwrite: every move uses `renamex_np(…, RENAME_EXCL)` on string paths (see FileCore's
  `FileOperations`); temporary names are `.renamer-<UUID>-<n>` in the item's own folder.
- Date tokens format with `en_US_POSIX` and the current time zone unless the context says otherwise.
- A heuristic or partial result is never applied silently: proposals with `error` are never in a plan.
- History lives in `~/Library/Application Support/renamer/history/` (injectable root in tests).

## Review Focus

1. Swap `a.txt`↔`b.txt` and a 3-cycle `a→b→c→a` must succeed (two-phase) – Task 6.
2. A failure halfway (injected) must roll back every completed move and leave the folder exactly as
   before – Task 6.
3. A crash after phase 1 (journal with some moves, temp names on disk) must be recoverable to the
   original names on next launch – Task 7.
4. Two files that end up with names differing only in case on a case-insensitive volume must both
   be flagged as a collision – Task 5.
5. A regex with a syntax error marks the step invalid with a message and leaves names unchanged –
   Task 2.

---

### Task 1: RenameEngine target, steps and text operations

**Files:** Modify `Package.swift` (targets `RenameEngine` → FileCore, `RenameEngineTests`);
Create `Sources/RenameEngine/RenameStep.swift`, `Sources/RenameEngine/TextOperations.swift`;
Test `Tests/RenameEngineTests/TextOperationsTests.swift`

**Interfaces:**
- Produces:
  - `public enum StepTarget: String, Codable, Sendable { case name, ext, filename }` (default `.name`).
  - `public enum CaseStyle: String, Codable, Sendable { case lower, upper, title, sentence, toggle }`
  - `public enum Occurrence: String, Codable, Sendable { case first, last, all }`
  - `public enum InsertPosition: Codable, Sendable, Equatable { case start, end, index(Int), afterText(String), beforeText(String) }`
  - `public struct RenameStep: Codable, Sendable, Identifiable, Equatable { public var id: UUID; public var isEnabled: Bool; public var target: StepTarget; public var kind: Kind }` with
    `public enum Kind: Codable, Sendable, Equatable` cases:
    `replace(find: String, with: String, occurrence: Occurrence, caseSensitive: Bool)`,
    `insert(text: String, at: InsertPosition)` (text is a template, Task 3),
    `removeText(String, occurrence: Occurrence, caseSensitive: Bool)`,
    `removeRange(from: Int, count: Int)` (0-based, Characters, clamped),
    `removeFirst(Int)`, `removeLast(Int)`, `changeCase(CaseStyle)`, `trim`,
    `normalizeWhitespace` (runs of whitespace → one space, trimmed),
    `removeDiacritics` (`folding(options: .diacriticInsensitive, locale: en_US_POSIX)`; å→a, ö→o),
    `replaceSpaces(with: String)`, `replaceCharacters(set: String, with: String)`,
    `unicodeNormalize(UnicodeForm)` (`enum UnicodeForm: String, Codable { case nfc, nfd }`),
    `regex(RegexOptions)`, `regexExtract(RegexOptions)` (Task 2), `number(NumberOptions)` (Task 4),
    `template(String)` (Task 3).
    `public var title: String` (short English summary for the list, e.g. "Replace “IMG_” with “”").
  - `enum TextOperations { static func apply(_ kind: RenameStep.Kind, to text: String) -> String }`
    for the context-free kinds.
- [ ] **Step 1: Failing tests** (one per kind): replace first/last/all, case-insensitive
  (`"IMG_img_"`, find `img_`, all, insensitive → `""`); insert at start/end/index 2/after "_"/
  before "_" (missing anchor → unchanged); removeRange clamped (`"abc"`, from 1 count 10 → `"a"`);
  removeFirst(2)/removeLast(2) on `"åäö"` → `"ö"`/`"å"`; case styles on `"hello wORLD ö"`:
  lower `"hello world ö"`, upper `"HELLO WORLD Ö"`, title `"Hello World Ö"`, sentence
  `"Hello world ö"`, toggle `"HELLO World Ö"`; normalizeWhitespace `"  a \t b  "` → `"a b"`;
  removeDiacritics `"Räksmörgås"` → `"Raksmorgas"`; replaceSpaces `"a b c"` `"_"` → `"a_b_c"`;
  replaceCharacters set `"[]"` with `"-"`; unicodeNormalize nfc turns `"a\u{30A}"` into `"\u{E5}"`
  (compare scalars). `RenameStep` round-trips through JSON for every kind.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add rename steps and text operations`.

### Task 2: Regex steps

**Files:** Create `Sources/RenameEngine/RegexStep.swift`; Test `Tests/RenameEngineTests/RegexStepTests.swift`

**Interfaces:**
- Produces: `public struct RegexOptions: Codable, Sendable, Equatable { pattern: String; replacement: String; caseInsensitive: Bool = false; multiline: Bool = false; dotMatchesNewlines: Bool = false; occurrence: Occurrence = .all; group: String? = nil /* regexExtract: number or name; nil = whole match */ }`
  and `public enum RegexError: Error, Equatable, Sendable { case invalidPattern(String); case unknownGroup(String) }`;
  `enum RegexStep { static func replace(_ text: String, _ o: RegexOptions) throws(RegexError) -> String; static func extract(_ text: String, _ o: RegexOptions) throws(RegexError) -> String; static func validate(_ o: RegexOptions) -> RegexError? }`.
  Replacement uses `$1`, `${name}`; named groups are converted to numbered templates via
  `NSRegularExpression` capture names (macOS 14 supports `(?<name>…)`; map `${name}` → `$n` by
  scanning the pattern's named groups in order). No match: `extract` returns the input unchanged.
- [ ] **Step 1: Failing tests:** `"IMG_20240621_1405"` pattern `IMG_(\d{4})(\d{2})(\d{2})_.*`
  replacement `$1-$2-$3` → `"2024-06-21"`; named `(?<y>\d{4})` with `${y}` works; greedy `a.*b`
  vs lazy `a.*?b` on `"a1b2b"` → `"X"` vs `"X2b"` (replacement `X`, first); case-insensitive;
  first occurrence only; extract group 1 / group `y` / whole match; invalid `"(["` → `.invalidPattern`
  with a non-empty message; `${nope}` → `.unknownGroup("nope")`.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add regex replace and extract steps`.

### Task 3: Tokens and templates

**Files:** Create `Sources/RenameEngine/Template.swift`, `Sources/RenameEngine/RenameContext.swift`;
Test `Tests/RenameEngineTests/TemplateTests.swift`

**Interfaces:**
- Produces:
  - `public struct RenameContext: Sendable { public var now: Date; public var timeZone: TimeZone; public var locale: Locale; public var extensionPolicy: ExtensionPolicy; public var imageMetadata: @Sendable (URL) -> ImageMetadata?; public init(…) }`
    with defaults `now: Date()`, `.current`, `en_US_POSIX`, `.lastWithCompound`, `ImageMetadataReader.read`.
  - `public struct ItemValues: Sendable` (what tokens see for one item: `item: FileItem`, `counter: Int?`, `counterPadding: Int`, `originalStem`, `originalExt`).
  - `public struct Template: Sendable, Equatable { public init(parsing: String) throws(TemplateError); public func render(_ values: ItemValues, _ context: RenameContext) -> (text: String, warnings: [String]) }`
  - `public enum TemplateError: Error, Equatable, Sendable { case unknownToken(String, position: Int); case unclosedBrace(position: Int); case badFormat(String, position: Int) }` with `message`.
  - Tokens (case-insensitive names): `name` (current stem), `filename` (original full name),
    `ext`/`extension`, `parent`/`parent.name`, `counter[:000]`, `date` (now, `yyyy-MM-dd`),
    `time` (now, `HH-mm-ss`), `now[:fmt]`, `created[:fmt]`, `modified[:fmt]`, `accessed[:fmt]`
    (default fmt `yyyy-MM-dd`), `year month day hour minute second` (of created, zero-padded),
    `exif.date[:fmt]`, `exif.camera` (make), `exif.model`. `{{` and `}}` are literal braces.
    Formats reject `/` and `:` → `badFormat` (use `-`). A missing value renders `""` and adds a
    warning like "No EXIF date for IMG_1.png".
- [ ] **Step 1: Failing tests:** fixed context (now 2026-12-03 10:00:00 UTC, tz UTC) and a
  FileItem built in a temp dir with `created` set via `setAttributes([.creationDate: …])`:
  `{created:yyyy-MM-dd}_{parent}_{counter:000}_{name}` with counter 1, parent "Photos", stem
  "Holiday" → `"2026-12-03_Photos_001_Holiday"` (created set to 2026-12-03); `{year}{month}{day}`;
  `{{literal}}` → `"{literal}"`; `{bogus}` → `unknownToken("bogus", position: 0)`; `{created`
  → `unclosedBrace`; `{created:yyyy/MM}` → `badFormat`; `{exif.date}` on a text file → `""` + 1
  warning; injected `imageMetadata` returning a date/camera → rendered.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add the token template engine`.

### Task 4: Numbering, sorting and the pipeline

**Files:** Create `Sources/RenameEngine/Pipeline.swift`, `Sources/RenameEngine/RenameProposal.swift`;
Test `Tests/RenameEngineTests/PipelineTests.swift`

**Interfaces:**
- Produces:
  - `public struct NumberOptions: Codable, Sendable, Equatable { start = 1; increment = 1; padding = 3; position: NumberPosition = .suffix; separator = "_"; resetPerFolder = false }`, `public enum NumberPosition: String, Codable, Sendable { case prefix, suffix }`.
  - `public enum SortKey: String, Codable, Sendable, CaseIterable { case naturalName, name, created, modified, size, exifDate, added }` + `ascending: Bool`.
  - `public struct Pipeline: Codable, Sendable, Equatable { public var steps: [RenameStep]; public var sort: SortKey = .naturalName; public var ascending = true }`
  - `public struct RenameProposal: Sendable, Identifiable, Equatable { public var id: URL { item.id }; public let item: FileItem; public let newName: String; public var status: RenameStatus; public var warnings: [String] }`
  - `public enum RenameStatus: Sendable, Equatable { case unchanged, ok, error(String) }`
  - `public enum PipelineEngine { public static func apply(_ pipeline: Pipeline, to items: [FileItem], context: RenameContext) -> [RenameProposal] }`
    — sorts items for numbering (`naturalName` = `localizedStandardCompare`; `added` = input
    order), counters per pipeline position (per folder when `resetPerFolder`), applies enabled
    steps in order to the chosen target (`name` = stem, `ext`, `filename` = whole), template/insert
    via Task 3, regex via Task 2 (a step whose regex/template is invalid makes every proposal
    `.error(message)`), number step inserts `separator` between number and name. Output order =
    input order. `status` here is only `.unchanged`/`.ok`/`.error`; Task 5 adds validation.
    Folders (`isDirectory`) get no extension split.
- [ ] **Step 1: Failing tests:** the spec's example pipeline (remove "IMG_", regex extract date,
  lowercase, spaces→_, insert `{created:yyyy-MM-dd}_` at start, number suffix padding 3, ext kept)
  on `["IMG_20240621 Beach.JPG", "IMG_20240622 Hike.JPG"]` gives exact expected names;
  numbering with start 10, increment 5, padding 4 prefix; resetPerFolder across two folders
  restarts; sort by size orders numbers; disabled step is skipped; ext target `.JPG`→lowercase
  `.jpg`; filename target on `archive.tar.gz`; invalid regex step → all `.error`; unchanged
  name → `.unchanged`.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add numbering, sorting and the rename pipeline`.

### Task 5: Validation, collisions and diff

**Files:** Create `Sources/RenameEngine/Validation.swift`, `Sources/RenameEngine/NameDiff.swift`;
Test `Tests/RenameEngineTests/ValidationTests.swift`, `Tests/RenameEngineTests/NameDiffTests.swift`

**Interfaces:**
- Consumes: `FileOperations.invalidNameReason` (FileCore, make it `public static`), `ProtectedPaths`.
- Produces:
  - `public enum Validator { public static func validate(_ proposals: [RenameProposal], protected: ProtectedPaths, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }, caseInsensitive: (URL) -> Bool) -> [RenameProposal] }`
    Errors (first that applies): invalid name (reason), protected (rule path), item and an
    ancestor both in the batch ("rename the folder in a separate batch"), two proposals with the
    same target key ("same new name as “x”"), target exists on disk and is not one of the batch's
    sources ("“x” already exists"). Warnings: leading dot ("will be hidden"), contains `:` ("Finder
    shows “:” as “/”"), only case/normalization changes (fine, noted). Target key = folder path +
    name, lowercased and NFC-normalized when `caseInsensitive(folder)`, else NFC only (APFS is
    normalization-insensitive). Default `caseInsensitive` reads `volumeSupportsCaseSensitiveNamesKey`.
  - `public struct NameDiff: Equatable, Sendable { public enum Part: Equatable, Sendable { case same(String), added(String), removed(String) }; public let parts: [Part]; public static func between(_ old: String, _ new: String) -> NameDiff }`
    (Character-level `CollectionDifference`, adjacent parts merged).
- [ ] **Step 1: Failing tests:** `a.txt→b.txt` + `c.txt→b.txt` both error; swap a↔b both ok
  (targets are batch sources); `x.txt→X.TXT` + `y.txt→x.txt` on case-insensitive → both error;
  same on case-sensitive closure → ok; target exists outside batch → error; `"a/b"` → error;
  protected rule → error; folder + its child in batch → both error; leading dot → ok + warning.
  NameDiff `"IMG_1.jpg"`→`"img_1.jpg"` = removed "IMG", added "img", same "_1.jpg".
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add rename validation, collision checks and name diff`.

### Task 6: Journal and two-phase execution with rollback

**Files:** Modify `Package.swift` (target `History` → FileCore, RenameEngine; `HistoryTests`);
Create `Sources/History/Journal.swift`, `Sources/History/RenameExecutor.swift`, `Sources/History/Mover.swift`;
Test `Tests/HistoryTests/RenameExecutorTests.swift`

**Interfaces:**
- Produces:
  - `public struct RenameEntry: Codable, Sendable, Equatable { public let original: String /* full path */; public let temporary: String; public let final: String }`
  - `public struct Journal: Codable, Sendable { public let id: UUID; public let created: Date; public var kind: Kind (.rename); public var entries: [RenameEntry]; public var completedPhase1: Set<Int>; public var completedPhase2: Set<Int>; public var state: State (.running, .done, .rolledBack, .failed); public var failures: [String: String] }`
  - `public protocol Mover: Sendable { func move(_ from: String, _ to: String) -> String? /* nil = ok, else error message */ }`;
    `public struct SystemMover: Mover` (renamex_np RENAME_EXCL); tests use `FailingMover(failAt: n)`.
  - `public final class JournalWriter: @unchecked Sendable` (serial; `init(directory: URL)`, `func write(_ journal: Journal) throws` — write temp file + `fsync` + `rename` over `<id>.json`).
  - `public struct RenameOutcome: Sendable { public let journal: Journal; public let renamed: Int; public let failures: [(path: String, message: String)] }`
  - `public actor RenameExecutor { public init(writer: JournalWriter, mover: any Mover = SystemMover()); public func execute(_ proposals: [RenameProposal]) -> RenameOutcome }`
    — only `.ok` proposals; writes the journal before phase 1; phase 1 every original → temp
    (journal written after each move); phase 2 temp → final (same); any failure: move back every
    completed step in reverse (phase 2 then phase 1), state `.rolledBack`, failures listed; success
    `.done`.
- [ ] **Step 1: Failing tests** (temp dir): plain batch of 3; swap a↔b; cycle a→b→c→a; case-only
  `x.txt→X.txt`; NFC rename; `FailingMover(failAt: 4)` on a 3-item batch (fails in phase 2) →
  folder listing identical to before, journal `.rolledBack`; journal file on disk after success is
  `.done` with 3 entries; contents preserved (each file has unique bytes).
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add the journaled two-phase rename executor`.

### Task 7: History store, undo and crash recovery

**Files:** Create `Sources/History/HistoryStore.swift`, `Sources/History/Recovery.swift`;
Test `Tests/HistoryTests/HistoryStoreTests.swift`, `Tests/HistoryTests/RecoveryTests.swift`

**Interfaces:**
- Produces:
  - `public final class HistoryStore: Sendable { public init(directory: URL); public static var defaultDirectory: URL; public func all() -> [Journal] /* newest first, unreadable files skipped and reported via `problems` */; public func unfinished() -> [Journal]; public func prune(olderThan days: Int, now: Date) }`
  - `public enum Undo { public static func plan(_ journal: Journal, fileExists: (String) -> Bool) -> [UndoItem] }`
    with `public struct UndoItem { current: String; restoreTo: String; problem: String? }` —
    problem when `current` is gone or `restoreTo` is taken by something else.
  - `public extension RenameExecutor { func undo(_ items: [UndoItem]) -> RenameOutcome }` (only
    items without problems; same two-phase journaled path, journal kind `.undo` referencing the original id).
  - `public enum Recovery { public static func rollBack(_ journal: Journal, mover: any Mover) -> Journal; public static func finish(_ journal: Journal, mover: any Mover) -> Journal }`
    — uses `completedPhase1/2` to put each file at its original (rollBack) or final (finish) name.
- [ ] **Step 1: Failing tests:** store lists newest first and skips a corrupt file; prune removes
  only old ones; undo after a successful rename restores names; undo item with a taken original
  gets a problem and is skipped; simulate a crash: journal with phase 1 complete for 2 of 3 and
  the temp files on disk → `rollBack` restores all originals, `finish` gives all finals; state
  updated and written.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add history, undo and crash recovery`.

### Task 8: Renamer UI

**Files:** Create `Sources/Renamer/Renamer/RenamerModel.swift`, `PipelineEditor.swift`,
`StepEditor.swift`, `PreviewTable.swift`, `RenameConfirmation.swift`;
`Sources/Renamer/History/HistoryModel.swift`, `HistoryView.swift`, `RecoveryBanner.swift`;
Modify `MainWindow.swift` (sections `.renamer`, `.history`), `FileListView.swift` (becomes the
preview's source list), `AppSettings.swift` (renamer defaults: number padding 3, date format
`yyyy-MM-dd`, default sort, history retention 90 days);
Test `Tests/RenamerTests/RenamerModelTests.swift`, `Tests/RenamerTests/HistoryModelTests.swift`

**Interfaces:**
- Consumes: `PipelineEngine`, `Validator`, `NameDiff`, `RenameExecutor`, `HistoryStore`, `Undo`, `Recovery`.
- Produces: `@MainActor @Observable final class RenamerModel` — `pipeline: Pipeline` (didSet →
  debounced 150 ms recompute on a detached task, stale results dropped by generation),
  `proposals: [RenameProposal]`, `counts: (changed, unchanged, errors, warnings)`,
  `func rename(selectedOnly: Set<URL>?) async -> RenameOutcome`, after which the file list is
  reloaded (`FileItem.load` of each new path). `HistoryModel`: `journals`, `undo(_:)`,
  `unfinished`, `rollBack/finish`.
- [ ] **Step 1: Failing tests:** RenamerModel with a temp folder: changing the pipeline updates
  proposals within 1 s; rename renames on disk and the list shows new names; error rows are never
  renamed; HistoryModel lists the rename and undo restores names.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: UI:** Renamer section = `HSplitView`: left pipeline list (Add Step menu grouped
  Text / Case / Regex / Numbering / Template; per row: enable toggle, title, duplicate, delete,
  drag to reorder; selected step's editor below with live validation messages), right
  `PreviewTable` (Original, New name with `NameDiff` highlighting — removed struck through in
  red-tinted, added in accent; Extension, Size, Created, Modified, Status chip with
  error/warning text as help), filter picker All / Changed / Problems. Toolbar: Rename Selected,
  Rename All (⌘R) — disabled with a help text while nothing is changeable. `RenameConfirmation`
  sheet: counts, the full list of changes (scrollable), the skipped rows and why, Rename / Cancel.
  After renaming: toast with "Renamed N, M failed" and an Undo button. History section: list of
  journals (date, kind, count, state chip), detail of entries, Undo button showing the undo
  preview first. `RecoveryBanner` at the top of the window when `unfinished` is not empty:
  "A rename was interrupted. Roll back (recommended) / Finish / Show details".
- [ ] **Step 6:** build, all tests, lint; run the app with the demo folder: add the spec's
  example pipeline, check preview, rename, undo, swap two names, check History, light + dark.
- [ ] **Step 7:** commit `Add the Renamer and History UI`.

### Task 9: Docs and version

- [ ] README (Configuration: Renamer settings; How to: build a pipeline, tokens table, regex
  examples, undo, recovery; screenshots of the pipeline/preview and History), CHANGELOG
  Unreleased, CLAUDE.md layout. Standards check. Commit `Document the renamer`.
