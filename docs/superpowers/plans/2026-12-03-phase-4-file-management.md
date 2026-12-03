# Phase 4: File Management Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Choose which files of a duplicate group to remove (selection rules with a recommended
keeper, or by hand), see the space it frees, move them to the Trash with a full summary first
(or, as a separate action, delete them permanently), and restore trashed files from History.

**Architecture:** FileCore gains `trash`, `restore` and `deletePermanently` on `FileOperations`.
DuplicateEngine gains `SelectionRule` and `Selection` (pure). History gains removal journals: the
plan is written before the first file moves and each result is appended to the progress file, so
a crash leaves a record of what went where. The app adds selection to the Duplicates results, a
removal confirmation, and Restore in History.

**Tech Stack:** Swift 6, `FileManager.trashItem(at:resultingItemURL:)`, `renamex_np(RENAME_EXCL)`
for restore, `FileManager.removeItem` for permanent deletion, SwiftUI, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-03-renamer-design.md` (§6.1 FileOperations, §6.3
selection rules, §6.4 History, §6.5 Duplicates and Confirmation summary, §7 Trash and clones,
§10 decision 4).

## Global Constraints

- Nothing is removed without a summary first: number of files, total size, full paths, files that can't be processed and why, expected space freed ("up to": APFS clones share storage).
- Removal means the Trash. Permanent deletion is a separate action in a menu, with a stronger confirmation, logged, and the UI says it can't be undone.
- A rule never selects every file of a group. Selecting every file by hand needs an extra confirmation.
- Rules select automatically only in identical groups; in likely-related groups only when the user applies a rule to that group, and the summary lists those files under "not identical, chosen by you".
- Protected paths are refused (per file, with the rule). Files where the Trash isn't available are reported "can't move to Trash", never deleted instead.
- Restore never overwrites: only if the trashed item is still there, is the same item, and the original path is free.
- Every failure is reported per file. File I/O off the main actor. Tests never touch user data (temporary folders; the real Trash is used only for generated files and they are deleted again).

## Review Focus

1. A file changed or replaced between the summary and the removal must not be removed in its place (identity check before each trash) — Task 3.
2. The app stopping in the middle of a removal leaves a journal that says which files are in the Trash and where — Task 3.
3. Restoring to a name that has been taken since must fail for that file, not overwrite — Tasks 1 and 3.
4. A group of 2 identical files with one already selected: "invert" must not end with both selected — Task 2.
5. Files removed outside the app between the scan and the removal are reported per file, and the rest still go — Task 3.

---

### Task 1: Trash, restore and permanent delete (FileCore)

**Files:** Modify `Sources/FileCore/FileOperations.swift`; Test `Tests/FileCoreTests/FileOperationsTests.swift`

**Interfaces:**
- Produces on `FileOperations` (actor): `trash(_ url: URL) -> Result<URL, FileOperationError>` (the
  item's URL in the Trash; refuses protected paths; `.trashUnavailable` when the volume has no Trash);
  `restore(_ trashed: URL, to original: URL) -> Result<Void, FileOperationError>` (`renamex_np`
  with `RENAME_EXCL`, so never overwrites; `.missing` when the trashed item is gone; `.exists` when
  the original name is taken; refuses protected targets); `deletePermanently(_ url: URL) -> Result<Void, FileOperationError>`
  (refuses protected paths). New error case `trashUnavailable`; a taken name is `.targetExists`, a gone item `.sourceMissing`.
- [ ] **Step 1: Failing tests:** trash a generated file, it is gone from its folder and exists at the
  returned URL; restore puts it back with its content; restore when the original name is taken
  fails with `.exists` and leaves both files; restore when the trashed item is gone fails with
  `.missing`; a protected path is refused by all three; deletePermanently removes the file.
  (Every test deletes what it put in the Trash.)
- [ ] **Steps 2–4:** fail, implement, pass. **Step 5:** commit `Add trash, restore and permanent delete`.

### Task 2: Selection rules (DuplicateEngine)

**Files:** Create `Sources/DuplicateEngine/Selection.swift`; Test `Tests/DuplicateEngineTests/SelectionTests.swift`

**Interfaces:**
- Produces: `public enum SelectionRule: Codable, Sendable, Hashable` (with `static let simple: [SelectionRule]` for the picker) with
  `keepOldest` (earliest modified, then created), `keepNewest`, `keepLargest`, `keepSmallest`,
  `keepShortestPath`, `keepInFolders([String])` (first listed folder that contains a file wins),
  `keepMatching(String)` (glob on the full path, `*` and `?`); `title`.
  `public enum Selection { static func keeper(in group: DuplicateGroup, rules: [SelectionRule]) -> URL`
  (rules in order break ties, then shortest path, then path order);
  `static func toRemove(in group:, rules:) -> Set<URL>` (every file but the keeper; never all);
  `static func inverted(_ selected: Set<URL>, in group:, rules:) -> Set<URL>` (never all: if inverting would
  select every file, the keeper stays unselected); `static func size(of selected: Set<URL>, in groups:) -> Int64` }.
- [ ] **Step 1: Failing tests:** each rule picks the expected keeper on a 3-file fixture; ties fall to
  the next rule then shortest path; `toRemove` is never the whole group (1- and 2-file groups);
  inverting `{}` in a 2-file group leaves one file unselected (Review Focus 4); savings sum only
  selected sizes and count a file once even if it is in two groups.
- [ ] **Steps 2–4; Step 5:** commit `Add selection rules and keeper recommendation`.

### Task 3: Removal journal and executor (History)

**Files:** Modify `Sources/History/Journal.swift` (kinds `trash`, `permanentDelete`, `restore`;
`removals: [RemovalEntry]?`), `Sources/History/JournalStorage.swift` (progress lines for removals),
`Sources/History/HistoryStore.swift`; Create `Sources/History/RemovalExecutor.swift`;
Test `Tests/HistoryTests/RemovalTests.swift`

**Interfaces:**
- Produces: `public struct RemovalEntry: Codable, Sendable, Equatable { original: String; size: Int64; identity: FileIdentity?; trashed: String?; failure: String?; restored: Bool }`;
  `public actor RemovalExecutor { init(writer:, operations: FileOperations); func trash(_ items: [FileItem]) -> RemovalOutcome; func deletePermanently(_ items: [FileItem]) -> RemovalOutcome; func restore(_ journal: Journal) -> RemovalOutcome }`;
  `public struct RemovalOutcome { journal; done: Int; failures: [JournalFailure]; freed: Int64 }`;
  `public enum Restore { static func plan(_ journal: Journal) -> [RestoreItem] }` (`RestoreItem { trashed; original; problem: String? }`).
  Journal written before the first removal; after each file a progress line `r <index> <trashed path>` (or `f <index> <message>`).
  Before each removal the file's identity and size are checked against the plan; a mismatch is a per-file failure.
- [ ] **Step 1: Failing tests:** trashing 3 generated files records each trashed path and frees their
  size; a file replaced after planning (different identity) is not trashed and is listed (Review
  Focus 1); a file deleted meanwhile is a per-file failure and the others still go (Review Focus 5);
  a journal whose progress stops after 1 of 3 (simulated crash) loads with that one trashed path
  and state `.running` (Review Focus 2); restore moves files back and records a `.restore` journal;
  restore plan marks taken names and missing trash items (Review Focus 3); a permanent-delete
  journal is kind `.permanentDelete` and has nothing to restore; older rename journals still load.
- [ ] **Steps 2–4; Step 5:** commit `Journal and run removals, and restore from the Trash`.

### Task 4: Selection and removal in the app models

**Files:** Modify `Sources/Renamer/Duplicates/DuplicatesModel.swift`, `Sources/Renamer/History/HistoryModel.swift`;
Test `Tests/RenamerTests/DuplicatesModelTests.swift`, `Tests/RenamerTests/RemovalModelTests.swift`

**Interfaces:**
- Produces on `DuplicatesModel`: `rules: [SelectionRule]` (default `[.keepOldest]`, saved in settings),
  `selected: Set<URL>`, `toggle(_ url:, in group:)`, `applyRules(to group: DuplicateGroup?)` (nil = all
  identical groups), `invert(group:)`, `clearSelection()`, `keeper(of:)`, `selectedSize`,
  `removalPlan() async -> RemovalPlan` (`RemovalPlan { items: [FileItem]; blocked: [(FileItem, String)]; chosenNotIdentical: [FileItem]; wholeGroups: [DuplicateGroup]; size: Int64 }`),
  `remove(_ plan:, permanently: Bool) async -> RemovalOutcome` (removes done files from the result;
  groups left with fewer than 2 files disappear). On `HistoryModel`: `restorePlan(for:) async`, `restore(_:) async`, `canRestore(_:)`.
- [ ] **Step 1: Failing tests:** after a scan, identical groups get every file but the keeper selected
  and related groups none; applying a rule to a related group selects in it and the plan lists those
  as `chosenNotIdentical`; selecting every file of a group by hand puts it in `wholeGroups`; a
  protected file is in `blocked`; trashing removes the files from the result and from disk, and
  the group of 2 disappears; restore from History brings them back.
- [ ] **Steps 2–4; Step 5:** commit `Select duplicates and remove them through the models`.

### Task 5: The removal UI

**Files:** Modify `ComparisonView.swift` (a Remove checkbox per file, "Keep (recommended)" mark),
`DuplicatesView.swift` (rule bar: rule picker, Apply to Identical Groups, Apply to This Group,
Invert, Clear; live "N selected · up to X freed"; Move to Trash… button; Delete Permanently… in a
menu), `RenamerApp.swift` (⌘⌫ Move to Trash…, in a Duplicates menu), `HistoryView.swift` (removal
journals: Restore… for trash, "can't be undone" for permanent deletes); Create
`Sources/Renamer/Duplicates/RemovalConfirmation.swift` (summary sheet; permanent delete needs a
checked "I understand these files can't be restored" and a red button; whole-group removals need
their own checkbox), `RestoreConfirmation` in `RenameConfirmation.swift`.
- [ ] **Step 1:** build; all tests; lint. **Step 2:** run the app on a generated demo folder on the
  Desktop: select, trash, check the Trash and the list, restore from History, permanent delete
  (generated files only); screenshots light + dark. **Step 3:** commit `Add selection, removal and restore to the app`.

### Task 6: Docs

- [ ] README (how-tos: choose what to remove, rules, Trash, permanent delete, restore; Settings
  for the rules; screenshots), CHANGELOG, CLAUDE.md. Standards check. Commit `Document file management`.
