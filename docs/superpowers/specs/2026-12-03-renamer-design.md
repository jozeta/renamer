# renamer: design

Date: 2026-12-03 · Status: approved 2026-12-03 · Source brief: the "Native macOS Power Renamer &
Duplicate Finder" specification given in the brainstorming session (summarised below; where this
document and the brief disagree, this document wins).

## 1. Intent

A native macOS utility for power users who manage large file collections (photos, video, documents,
archives, source code). It combines:

1. **Renamer**: a multi-step rename pipeline with tokens, regex, numbering and dates, a live preview
   that shows every problem before anything is touched, safe staged execution and undo.
2. **Duplicates**: a scanner that finds exact duplicates (cryptographic hash) and *likely* related
   files (name, metadata, fuzzy, perceptual image similarity), gives every match a 0–100 score that
   explains itself, and manages removal safely (Trash by default).
3. **History**: every operation logged, with undo for renames and restore for files moved to Trash.

It must feel like a professional Mac utility next to ForkLift, Transmit and DaisyDisk: dense,
restrained, keyboard-friendly, never blocking.

## 2. Goals, non-goals, anti-goals

**Goals (in priority order):** powerful, flexible renaming; accurate duplicate detection with
transparent scoring; safe file management; good performance on 100k+ files; a native Mac UX.

**Non-goals for v1** (the architecture leaves room for them, nothing is built): Finder context
menu / Services / extensions, Quick Look panel, custom token definitions, scripting or a rule
automation engine, batch profiles, App Store distribution, notarized releases, Swedish UI, moving
files into new folders as part of a rename, pause/resume across app launches.

**Anti-goals (a failure even if it "works"):**
- Any file overwritten, deleted or renamed without the user having seen it in a preview/summary.
- A heuristic score shown as if it were a probability or as proof of identical content.
- A visible control that does nothing, placeholder features presented as done, or mock data in the UI.
- The main thread blocked by file I/O, hashing or thumbnailing.
- Silently skipped failures: every file that failed is listed with its reason.
- Bypassing macOS privacy (TCC) or permissions.

## 3. Decisions made in the session

| Topic | Decision |
|---|---|
| Look | **Native macOS look, Låda Glass as accents.** `NavigationSplitView` sidebar, native `Table`, `.inspector`, toolbars, system colours, light and dark. Låda Glass supplies `LGChip`, `LGStateView` (empty/loading/error/success), toasts, `LGAboutView`, settings rows. No frosted glass or `lgBackdrop` on work surfaces. Recorded as a reasoned waiver in `.claude-standards`. |
| Language | **English UI only**, every user-visible string in a String Catalog (`Localizable.xcstrings`) so Swedish can be added later. Date tokens format with `en_US_POSIX` by default (same pipeline gives the same names on every Mac); the locale is a setting. |
| Packaging | SwiftPM stays the build system. A script (`scripts/build-app.sh`) builds a **universal (arm64 + x86_64) `.app` bundle**, ad-hoc signed, **not sandboxed**, not for the App Store. `swift run` remains for development. |
| Saved data | **C: JSON for history and presets, SQLite (system `SQLite3` module, no third-party code) for the hash cache.** |
| Execution | Build phases 1–5 in order without stopping between them, test-first; stop only for decisions that are the user's. |

## 4. Constraints

- macOS 14+, Swift 6 toolchain (installed: Swift 6.4, Xcode 27.2). Move the package to
  swift-tools-version 6.0 with strict concurrency.
- No third-party dependencies. Apple frameworks only: SwiftUI, AppKit, Foundation, CryptoKit,
  ImageIO, CoreGraphics, Accelerate, AVFoundation (video duration), UniformTypeIdentifiers,
  QuickLookThumbnailing, SQLite3.
- No network requests of any kind.
- Repo standards (`~/Desktop/code/tools/standards/STANDARDS.md`): README with screenshots grid,
  CHANGELOG, version shown in-app from `VERSION`, CI green (`swift test`, SwiftLint).
- Tests never touch user data: fixtures are generated in temporary directories.

## 5. Approaches considered

**Overall shape:** one sensible approach given the brief and the SwiftPM scaffold: engines as
UI-free SwiftPM library targets, a thin SwiftUI/AppKit app on top. Alternatives (an Xcode project,
logic inside view models) were dropped: an Xcode project adds friction to CI and the existing
scaffold; logic in view models can't be tested without the UI.

**Saved data (the one real choice):**
- A. JSON for everything: simplest, but a 300k-entry hash cache is a 30–60 MB file read and
  rewritten whole, which defeats incremental scanning.
- B. SwiftData for everything: Apple-native, but awkward from background actors, fragile
  migrations, clumsier tests under SwiftPM.
- **C. (picked)** JSON for history and presets (readable, export for free), SQLite for the hash
  cache (indexed lookups so unchanged files are not re-hashed).

**Look:** A native + Låda accents (picked), B full Låda Glass (fights "restrained, dense"),
C own design without Låda.

## 6. Architecture

SwiftPM targets (dependencies point downward only; engines never import SwiftUI/AppKit):

```
Renamer (executable: SwiftUI + AppKit app)
 ├─ RenameEngine     pipeline, steps, tokens, validation, rename plan
 ├─ DuplicateEngine  candidate filtering, hashing, scoring, grouping, selection rules
 ├─ History          operation log, undo/restore planning
 └─ FileCore         scanning, metadata, file operations, hash cache, protected paths
```

`RenamerCore` (scaffold placeholder) is replaced by these targets; each has its own test target.

### 6.1 FileCore

- **`FileItem`** (value type, `Sendable`): URL, file resource ID (for hard-link detection), volume
  ID, name, stem, extension(s), size, creation / modification / access dates, UTType, isHidden,
  isPackage, isSymlink, isReadable/isWritable. Lazy extra metadata (`ImageMetadata`: EXIF date,
  camera make/model, pixel size; `MediaMetadata`: duration) loaded on demand through an actor with
  a small cache.
- **`Scanner`**: async, cancellable enumeration over several roots with `ScanOptions` (recursive,
  max depth, include hidden, follow symlinks = off by default, descend into packages = off by
  default, include/exclude extensions and UTTypes, excluded folders, min/max size). Emits batches
  and `ScanProgress` (files seen, errors, rate, current path) via `AsyncStream`. Pause = an async
  gate the workers wait on. Unreadable items become `ScanIssue`s, never dropped silently.
- **`FileOperations`** (actor): `rename(from:to:)` via `FileManager.moveItem` within the same
  directory; `trash(_:) -> trashedURL` via `FileManager.trashItem(at:resultingItemURL:)`;
  `restore(trashedURL:to:)`; `deletePermanently(_:)`. Every call returns a typed result
  (`.done`, `.failed(FileOperationError)`), never throws away a failure.
- **`ProtectedPaths`**: default list (`/System`, `/Library`, `/usr`, `/bin`, `/sbin`, `/private`,
  `/Applications`, `~/Library`, the contents of packages such as `.photoslibrary`), user-editable.
  Rename and delete refuse anything under a protected path; the preview/summary shows why.
- **`HashCache`**: SQLite at `~/Library/Application Support/renamer/hash-cache.sqlite`; key =
  (volume UUID, file resource ID, path), validated by size + modification date; stores algorithm,
  partial hash, full hash, perceptual hashes. Entries for missing files are pruned on scan.
- **Remembered folders**: plain bookmarks (`URL.bookmarkData`) so default scan locations survive
  renames/moves of those folders. (Security-scoped bookmarks only matter in a sandbox; the code
  goes through one `FolderAccess` type so turning the sandbox on later is local.)

### 6.2 RenameEngine

- **`RenameStep`**: a `Codable` enum, one case per operation family, each with its options and an
  `isEnabled` flag:
  `replace` (text, first/all/last, case sensitivity), `insert` (text or template, at start / end /
  index / after match), `remove` (text, range by position, first N, last N), `changeCase` (lower,
  upper, title, sentence, toggle), `trim` / `normalizeWhitespace`, `removeDiacritics`,
  `replaceCharacters` (spaces → `_`/`-`/custom, special characters), `regex` (pattern, template
  with `$1`/`${name}` groups, case-insensitive, multiline, dot-matches-newline; greedy/lazy is part
  of the pattern), `regexExtract` (keep only the match / a group), `number` (start, increment,
  padding, prefix/suffix position, separator, reset per folder), `template` (whole-name template
  with tokens).
- **Target of a step:** name only (default), extension only, or full filename. The extension is
  kept separately unless a step explicitly targets it.
- **`Pipeline`**: ordered `[RenameStep]` + sort order (name, natural name, created, modified, size,
  EXIF date, manual) used for numbering. Pure function
  `apply(pipeline, items, context) -> [RenameProposal]`; `context` carries "now", locale, and the
  per-folder counter state, so tests are deterministic.
- **Tokens:** `{name}`, `{filename}`, `{ext}`/`{extension}`, `{parent}`, `{parent.name}`
  (alias), `{counter}` / `{counter:000}`, `{date}`, `{time}`, `{created[:fmt]}`,
  `{modified[:fmt]}`, `{accessed[:fmt]}`, `{now[:fmt]}`, `{year}`…`{second}` (of the creation
  date), `{exif.date[:fmt]}`, `{exif.camera}`, `{exif.model}`. Formats use ICU patterns
  (`yyyy-MM-dd`); the UI offers presets (YYYY-MM-DD, YYYYMMDD, YYYY-MM-DD_HH-mm-ss, DD-MM-YYYY,
  HH-mm-ss). Missing values (no EXIF) render as empty and the proposal gets a warning. A template
  parser reports unknown tokens and bad formats with their position.
- **Validation → `RenameStatus`** per proposal: `unchanged`, `ok`, `warning(…)`, `error(…)`.
  Errors: empty name, `/` or NUL, name > 255 UTF-8 bytes, leading `.` that would hide the file
  (warning), `:` (warning: Finder shows it as `/`), target exists on disk and is not part of the
  batch, two proposals with the same target, protected path, regex compile error (whole step marked
  invalid, error shown on the step). Collisions are compared with the volume's rules: case- and
  Unicode-normalization-insensitive keys on case-insensitive volumes
  (`volumeSupportsCaseSensitiveNamesKey`).
- **`RenamePlan`**: built only from proposals without errors (and the user's selection). Execution
  is two-phase: (1) every file in the plan is moved to a unique temporary name in its own directory
  (`.renamer-<uuid>-<n>`), (2) each temporary name moves to its final name. This handles swaps,
  cycles and case-only renames uniformly. On any failure, completed moves are reversed in reverse
  order; files that cannot be reversed are reported with both paths. The plan is written to History
  *before* phase 1 starts, so a crash mid-way leaves a recoverable record.
- **Diff highlighting:** a character-level diff (`CollectionDifference` on characters) between old
  and new names, used by the preview.

### 6.3 DuplicateEngine

Pipeline per scan (each stage cancellable, with progress):

1. **Collect** `FileItem`s from FileCore. Collapse hard links (same resource ID) into one entry;
   they are the same file, never "duplicates".
2. **Exact:** group by size → for groups of ≥ 2, partial hash (first + last 64 KiB) → full
   streaming hash (1 MiB chunks, `FileHandle`/`read`) for groups still tied. SHA-256 default;
   SHA-1 and MD5 (`CryptoKit.Insecure`) as options labelled "compatibility". Concurrency limited
   (default 4 concurrent reads, setting). Results cached in `HashCache`. Zero-byte files form their
   own group flagged "empty files".
3. **Similar** (each criterion optional): to avoid O(n²), candidates are **blocked** first:
   normalized stem (lowercased, diacritics removed, numbered suffixes like ` (1)`, `_001`, ` copy`
   stripped), token sets, and size/extension buckets; pairs are compared only within blocks, and
   oversized blocks are capped with a warning. Similarity measures: Levenshtein (normalized),
   Jaro-Winkler, token Jaccard, metadata (size ratio, dates within tolerance, same UTType, image
   pixel size, EXIF date/camera, video duration).
4. **Perceptual images** (phase 5): aHash, dHash, pHash (32×32 grayscale via CoreGraphics, DCT via
   Accelerate, 64-bit hash), compared by Hamming distance; candidate search with a BK-tree.
5. **Score and group.**

**Scoring (`MatchScorer`)**: produces `MatchEvidence` = a list of `(criterion, observed value,
contribution)` plus a total and a kind:
- `identical` (same full cryptographic hash): always **100%**, kind "Identical content".
- Everything else is a weighted heuristic, **capped at 99%**, kind "Visually similar"
  (perceptual) or "Likely related" (name/metadata). Weights and thresholds live in
  `ScoringConfiguration` (Codable, editable in Settings, with reset). Starting weights follow the
  brief's illustrative table (same name + size ≈ 95, similar name + size ≈ 85, pHash near-match ≈
  92, similar name only ≈ 65) and are tuned with test fixtures.
- Categories (configurable): 100 exact, 90–99 very high, 75–89 high, 50–74 possible, < 50 not shown
  by default.
- The UI text always says "score", never "probability", and every group shows its explanation,
  e.g. "92 – Visually similar: same image content, different resolution (4032×3024 vs 1600×1200),
  similar name".

**Grouping:** exact groups are cliques by hash. Similarity groups are built per pair above the
threshold and merged with union-find; a group shows its lowest pairwise score so a weak link is
visible, and the comparison view shows every pair.

**Selection rules (`SelectionRule`)**: keep oldest / newest / largest / smallest / shortest path /
in preferred folder (ordered list) / matching a path pattern; "select all but the kept one", invert,
manual override. The **recommended keeper** per group is computed by the active rules and marked.
A rule never selects every file of a group; a manual selection of all files needs an extra
confirmation. Storage savings are recomputed live (sum of selected sizes; APFS clones may make the
real saving smaller, said in the summary).

### 6.4 History

- One JSON file per operation in `~/Library/Application Support/renamer/history/`
  (`<ISO date>-<kind>-<id>.json`): kind (rename, trash, permanentDelete, scan), timestamp, items
  (old/new path, trash location), results per item, summary counts. Retention setting (default:
  keep 90 days).
- **Undo rename:** builds a reverse `RenamePlan`, validated against the disk now (file still at its
  new name, original name free); the same preview/validation UI shows what will and won't be
  undone before executing.
- **Restore from Trash:** moves the trashed item back if it still exists in the Trash and the
  original path is free; otherwise the item is listed as not restorable with the reason.
- Permanent deletions are logged, and the UI states they can't be undone.

### 6.5 App (UI)

- **Window:** `NavigationSplitView` with a sidebar (Renamer, Duplicates, History), toolbar,
  `.inspector` (file details, step/settings detail), and a bottom status bar (selection count, total
  size, current task with progress and cancel, last result). Minimum window ~ 900 × 560.
- **Renamer:** left of the workspace the pipeline list (add from a menu of step types, enable
  toggle, drag to reorder, duplicate, delete; each step's editor inline or in the inspector); main
  area the preview `Table` (original, new name with changed parts highlighted, extension, size,
  created, modified, status), sortable, filterable to "changed / problems". Files are added by
  drag and drop, `NSOpenPanel` (files and folders, recursive option) and filters. Buttons: Rename
  selected, Rename all (disabled with a reason while errors remain; errored rows are skipped and
  listed). Preview updates are debounced and computed off the main actor.
- **Duplicates:** scan setup (folders list, options, methods, thresholds), progress view (files
  scanned/remaining, rate, current stage, ETA when stable, errors), results as an outline of groups
  (score chip, file count, total size, potential saving, method, explanation) with file rows (name,
  path, size, dates, type, hash, thumbnail via QuickLookThumbnailing for images, file icon
  otherwise). Comparison view for 2+ selected files. Selection rule bar, live savings, "Move to
  Trash…" and, separately, "Delete permanently…" (in a menu, with a stronger confirmation).
  Export CSV / JSON (phase 5).
- **Confirmation summary** (rename and delete): number of files, total size, full paths, files
  that can't be processed and why, expected storage recovered.
- **History:** list of operations; detail shows items and results; Undo / Restore buttons where
  possible.
- **Settings scene:** General (start section, appearance, default scan locations, confirmations),
  Renamer (numbering, date format and locale, default sort, extension handling, preview), Duplicates
  (algorithm, thresholds, weights, exclusions, image similarity, metadata tolerances, concurrency),
  Safety (default delete behaviour = Trash, protected folders, confirmations, history retention).
  Stored in `UserDefaults` through one `Settings` type.
- **About:** `LGAboutView` with the version from `VERSION` (single source; a test keeps the
  compiled constant in step with the file, and the bundle script writes it into Info.plist).
- Every async state uses `LGStateView` (empty, loading, error, success). Keyboard: ⌘O add, ⌘R rename,
  ⌘⌫ move to Trash, ⌘Z undo last operation (in History), ⌘1–3 sections, full keyboard navigation.
  VoiceOver labels on all controls.
- Sections and controls appear only when they work (e.g. "Delete permanently" ships with phase 4).

## 7. macOS limits to respect

- **Privacy (TCC):** Desktop, Documents, Downloads, removable and network volumes prompt on first
  access; other apps' containers and Mail/Messages need Full Disk Access. The app reports access
  errors per file and explains how to grant access; it never works around it.
- **Creation date** is unreliable on some volumes (FAT, SMB); **access date** is often stale
  (macOS updates it lazily). Both are shown as-is, with a note in the token help.
- **Trash** isn't available on some network/external volumes: those files are reported as "can't
  move to Trash"; permanent deletion is only offered as the separate explicit action.
- **Case-insensitive APFS/HFS+**: case-only renames and collisions need the two-phase strategy and
  case-insensitive keys (6.2).
- **APFS clones** share storage: deleting a clone frees little; savings are labelled "up to".
- A non-sandboxed, ad-hoc-signed app shows a Gatekeeper warning on other Macs; notarization is out
  of scope for v1.

## 8. Phases (each ends with a green build, tests, and an updated CHANGELOG)

1. **Foundation:** Swift 6 package with the module targets, app window with sidebar/status bar/
   settings shell/About, `FileItem`, `Scanner`, metadata (incl. EXIF), `ProtectedPaths`,
   `FileOperations` (rename only), bundle script.
2. **Renamer:** steps, tokens and template parser, regex, numbering, dates, validation and
   collisions, live preview UI with diff highlighting, two-phase execution with rollback, History
   log + rename undo (History section appears here).
3. **Duplicate finder:** exact hashing with cache, name/metadata/fuzzy similarity with blocking,
   scorer with explanations, grouping, results UI, comparison view.
4. **File management:** selection rules, keeper recommendation, live savings, Trash + restore,
   permanent delete, confirmation summaries, History for deletions.
5. **Advanced:** perceptual hashing (aHash/dHash/pHash), saved presets (import/export JSON),
   CSV/JSON duplicate reports, performance pass on a generated 100k-file fixture, README with
   screenshots.

Each phase gets its own implementation plan. Version: minor bump per phase (0.2.0 … 0.6.0), recorded
locally; nothing is pushed (no remote).

## 9. Testing

XCTest (as scaffolded). Unit tests for every step, regex handling, tokens and date formatting,
numbering, validation and collisions (incl. case-only, normalization), cycle/swap execution and
rollback (with injected failures), hashing (known vectors), similarity measures, scorer, grouping,
selection rules, trash/restore planning, history round-trips. Edge-case fixtures: Unicode and
Swedish names (å ä ö, NFC vs NFD), 255-byte names, `archive.tar.gz`, hidden and empty files,
read-only files and folders, same names in different folders, large (sparse) files, symlinks and
hard links, interrupted operations. All in temporary directories.

## 10. Calls made after the builder review

These were settled by the designer (not the user) and can be changed:

1. **Files and folders can be renamed**, but a batch may not contain an item together with one of
   its ancestors: that row gets an error ("rename the folder in a separate batch"). Adding a folder
   asks whether to add *the folder itself* or *its contents* (recursive option). So the two-phase
   plan only ever renames siblings-in-place, never a path that another move changes.
2. **Protected paths use "most specific rule wins"** with allow and deny entries. Defaults deny
   `/System`, `/Library`, `/usr`, `/bin`, `/sbin`, `/private`, `/Applications`, `~/Library`,
   package contents; and allow `~/Library/Mobile Documents` (iCloud Drive) and
   `~/Library/CloudStorage` (Dropbox, OneDrive, Google Drive …). The rule set is injected, so tests
   use their own (fixtures live under `/private/var/folders`).
3. **Cloud placeholders are never downloaded.** Files whose
   `ubiquitousItemDownloadingStatus` isn't `current` (and File Provider items that aren't
   materialized) are matched on name and metadata only; hashing, thumbnails and perceptual hashing
   skip them, and the scan reports "N files not on this Mac, compared by name and metadata only".
   Renaming them is fine (it doesn't need their content).
4. **Selection rules auto-select only in "Identical content" groups.** In "Likely related" and
   "Visually similar" groups nothing is pre-selected; the user selects manually or applies a rule
   to that group explicitly, and the confirmation summary lists those files under "not identical,
   chosen by you".
5. **Crash recovery is real.** A rename writes its plan to a journal before phase 1 and appends
   each completed move as it happens (fsync'd). On launch, an unfinished journal shows a banner:
   *Roll back* (default) or *Finish*, previewed like any rename; leftover `.renamer-*` names are
   resolved from the journal.
6. **Extension = the last component**, except a known compound list (`tar.gz`, `tar.bz2`,
   `tar.xz`, `tar.zst`) that counts as one. Setting "Extension handling": *last component*
   (default, with the compound list) / *last component only* / *everything after the first dot*.
7. **One plan per phase**, each written right before that phase is built; phases follow each other
   without waiting for approval.

## 11. Left to the builder

File and type names beyond those above, exact UI layout details within the structure in 6.5, the
starting score weights (tuned with fixtures), chunk sizes and default concurrency, the bundle
script's details, the app icon.
