# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Native macOS power renamer and duplicate finder for power users with large file collections:
a multi-step rename pipeline with live preview and undo, a duplicate finder with explained 0–100
scores, and an operation History. Swift 6 / SwiftUI + AppKit, macOS 14+, no third-party code.

**The design is `docs/superpowers/specs/2026-12-03-renamer-design.md`; read it before changing
behaviour.** Build order is its five phases (section 8), one implementation plan per phase in
`docs/superpowers/plans/`.

## Commands

```sh
./run-app.sh        # builds and opens the app with its own icon (or: claude-update)
swift build
swift test
swiftlint           # if installed (brew install swiftlint)
```

`scripts/build-app.sh` builds `dist/renamer.app` (universal arm64 + x86_64, ad-hoc signed;
`--native` for this Mac only). `scripts/release.sh` builds it universal, signs it with Developer ID,
notarizes and staples it, and packs `dist/renamer-<version>.zip` (profile `RENAMER_NOTARY_PROFILE`,
default `LadaNotary`). `open -a dist/renamer.app <folder>` adds a folder from the shell,
which is the easiest way to drive the app in a check. `swift scripts/make-test-files.swift [folder]`
builds sample files for every scenario (default `~/Desktop/renamer-test-files`, outside the
protected temporary folders); add a file there when a new scenario appears.

## Layout (target state; built up phase by phase)

- `Package.swift`: SwiftPM manifest (macOS 14+)
- `Sources/FileCore/`: scanning, file metadata (incl. EXIF), file operations, protected paths,
  SQLite hash cache
- `Sources/RenameEngine/`: rename steps, pipeline, tokens, validation, two-phase rename plan, presets
- `Sources/DuplicateEngine/`: hashing, perceptual image hashes and BK-tree, similarity, scoring with
  evidence, grouping, selection rules, CSV/JSON reports
- `Sources/History/`: operation journal, undo and Trash-restore planning
- `Sources/Renamer/`: the SwiftUI app; `DesignSystem/LadaGlass.swift` is the copied Låda Glass file;
  `Files/` (list and preview table), `Renamer/` (pipeline editor, step editor, confirmation),
  `Duplicates/` (setup, progress, results, comparison, selection bar, removal confirmation),
  `History/` (history, undo, restore, recovery banner), `Settings/`
- `Tests/<Target>Tests/`: XCTest per target; `Tests/PerformanceTests` runs 100,000 generated files
  against the budgets in `docs/performance.md`, only with `RENAMER_PERF=1` (use `-c release`)

Engines never import SwiftUI or AppKit; the app never touches the file system except through
FileCore.

## Rules that matter here

- **Safety first.** Nothing is renamed, moved or deleted without a preview/summary; delete means
  Trash unless the user chose the separate permanent-delete action; never overwrite; every failure
  is reported per file. Renames are two-phase (temporary names, then final) with a journal written
  before the first move and after each move, and rollback on failure.
- **Scores:** only identical full hashes score 100; heuristics are capped at 99 and always carry
  their evidence. Never call a score a probability. Auto-selection only in identical groups.
- **Cloud placeholders** (iCloud / File Provider items not on disk) are never downloaded: no
  hashing, thumbnails or perceptual hashing for them.
- **Main thread stays free:** file I/O, hashing and thumbnails run off the main actor, cancellable,
  with progress.
- **Tests never touch user data:** generated fixtures in temporary directories; protected-path
  rules are injected.
- No placeholder controls: a section or button appears only when it works.
- Gotchas learned in phase 1: `URL` decomposes names to NFD, so FileCore builds rename paths as
  strings and reads real names from `.nameKey`; Foundation's `resolvingSymlinksInPath` strips
  `/private` (ProtectedPaths uses `realpath`); the main scene is a single `Window`, not a
  `WindowGroup` (WindowGroup opened a new window per Finder "open"); keyboard shortcuts go on menu
  commands, not toolbar buttons; SwiftPM doesn't extract strings into the String Catalog (fill it
  when a second language is added).
- Gotchas learned in phase 2: `HSplitView` takes its content's ideal height, so wrap it in
  `FillingSplitView` (MainWindow.swift), or an empty state shrinks it and a flexible pane pushes
  the window's content off screen; never put `.fixedSize(horizontal: false, vertical: true)` on
  text in the main window (narrow layout passes make it huge and inflate the whole window); journal
  dates are stored with milliseconds so operations in the same second keep their order; all renames
  and undos go through the one `RenameExecutor` that `HistoryModel` owns; the app renames exactly
  the plan the user confirmed (`RenamerModel.rename(_ plan:)`), never a recomputed one. Foundation's
  `createDirectory(at:)` stores names decomposed (NFD); to make an NFC name in a
  test use `mkdir` or `open` with a path string. Journal entries record each item's (device, inode);
  recovery and undo go by it, not by the progress file or the name alone.
- Gotchas learned in phase 3: the scan always scores pairs down to 50 and the minimum score is a
  display filter, so lowering it on the results needs no new scan; savings are claimed only for
  identical groups (related files aren't copies); `NameNormalizer.stem` (strips `_001`) is only the
  blocking key, scoring uses `copyStem` so numbered series stay apart.
- Gotchas learned in phase 4: removals and restores are journals too (`kind` trash /
  permanentDelete / restore, `removals` instead of `entries`); an interrupted one is not a rename to
  recover (`Kind.isRemoval`). Each file is checked (inode, size, date) right before it is removed.
  Restore goes through `renamex_np(RENAME_EXCL)` and takes the original as a path string. A bottom
  `safeAreaInset` on the `NavigationSplitView` doesn't shrink the detail column; put it on the
  detail content. `.tint(.red)` needs `.borderedProminent` to show on macOS.
- Gotchas learned in phase 5: never sort or filter the file list in a view's `body` (100,000 rows
  froze the window); `VisibleRows` does it off the main thread. Cancelling a task doesn't stop work
  it handed to `Task.detached`, so repeated requests pile up: wait for the work in flight and run
  only the newest (`RenamerModel.schedule`, `VisibleRows`). Background loops over many files need
  an `autoreleasepool` per file or folder, or Foundation's temporary objects grow to gigabytes.
  `url.standardizedFileURL` makes a new URL and drops prefetched resource values; a listing's
  children come back as `/private/var/…` while standardized items are `/var/…` (FileItem keeps the
  standardized one). Dictionaries keyed by bridged `NSString` paths are slow; call
  `makeContiguousUTF8()` first. Compile regexes once per run (`RegexStep.Prepared`). A toolbar
  `Menu` shown as an icon is read by VoiceOver as its symbol's name ("Share"); show its title.
  Imported presets are decoded only after a size check and checked like the step editor's ranges.
  Profile with `sample <pid>` while the perf test or the app runs.
- Gotchas learned in review-and-control: the duplicate results go through `shownGroups`, worked
  out off the main thread with the "between folders" filter, the not-duplicates list and each
  file's protection reason (resolving paths for 100,000 files would block the main thread);
  `settleShown()` waits for it in tests. `selected` has a private setter: other files change it
  through `toggle`, `unchoose` and `unchooseLocked`. Quick Look needs a responder in the window's
  chain (`QuickLook.attach(to:)` puts it after the window); import `QuickLookUI`, not `Quartz`. App
  tests that build a `FileItem` need `@testable import FileCore`. Collisions are fixed in the
  `Validator`, not the pipeline, so Rename Selected works them out again for its subset.
- Never create models in a view's `init` (or `@State` initial values): `MainWindow.init` runs inside
  the App's `body`, which tracks everything read there, so new models whose previews finished
  re-ran the App body ~66 times a second (100% CPU idle, window and divider that wouldn't stay
  resized). `Workspace` makes them once in `RenamerApp.init`. To find such a loop, add
  `let _ = Self._printChanges()` to bodies temporarily and count the lines (`ps -o %cpu` at idle
  should be ~0).
- Driving the app in a check: System Events' `entire contents` returns nothing for this window;
  walk `UI elements` recursively, select list rows with `set selected of row n` (lists in tree
  order: sidebar, steps, preview) and set text fields with `set value`. The window doesn't always
  open in the same place, so press controls by their accessibility path (sheets are
  `group 1 of sheet 1 of window 1`) rather than clicking screen coordinates. Temporary folders are
  under `/private`, which is protected by default, so demo files go in a folder you allow.
- UI text in English, all strings in the String Catalog; date tokens default to `en_US_POSIX`.

## Design

Native macOS look with Låda Glass 2.5.0 as accents (decision 2026-12-03, waiver in
`.claude-standards`): `NavigationSplitView`, native `Table`, `.inspector`, toolbars and system
colours, light and dark. Use Låda's `LGChip`, `LGStateView`, toasts, `LGAboutView` and settings
rows; no frosted `lgBackdrop`/`lgPanel` on work surfaces. Don't edit the vendored copy (update it
when `claude-check` says it's old). Keyboard accessible, VoiceOver labels on every control. The
375 px rule is for web apps; here the window has a minimum size (~900 × 560).

## Working agreements

- This repo follows the app standards in `~/Desktop/code/tools/standards/STANDARDS.md` (rule IDs,
  severities). `claude-check --repo .` checks it; decisions and reasoned waivers go in `.claude-standards`.
- Plan before building; implement in small, tested steps (failing test first).
- Never commit secrets. `.env` files are gitignored; commit only `.env.example` with placeholders.
- Untrusted data (file names, metadata, EXIF, imported presets) is shown as plain text, never
  interpreted; imported presets are validated; no `eval`-style execution; no network requests.
- Keep CI (`.github/workflows/ci.yml`) green; record user-visible changes under "Unreleased" in
  `CHANGELOG.md`.
- Version 0.2.1 (in `VERSION`). Shown in the app's About view, read from that file. Bump it on
  every push that changes the app (patch: fixes, minor: features, major: breaking changes), and in
  the same commit move "Unreleased" under the new version and update the README's version and
  "What's new".
- The README stays detailed: what it is, installation, configuration and settings, how-tos, and
  screenshots in a grid with a caption under each.
- Public GitHub repo: `jozeta/renamer` (branch `main`). Don't push or publish releases unless asked.
