# Review and control: eight features

Date: 2026-12-06. Source: features 2, 3, 5, 6, 7, 11, 15 and 17 of the research report
(`PRODUCT_RESEARCH_AND_FEATURE_ROADMAP.md`, not committed). Read with the main design,
`2026-12-03-renamer-design.md`; its rules (safety first, scores never probabilities, no network,
no third-party code, main thread free, a control appears only when it works) all still hold.

## 1. Intent

The research found that the loudest complaint about duplicate finders is what happens *after* the
scan: users can't check matches easily, can't fence off folders, and can't make a dismissed match
stay dismissed. On the rename side, the gaps are collisions that block a batch, steps that can't be
limited to some files, and thin numbering. These eight features give the user more control and
better ways to check, without new detection engines.

**Success:** a user can compare a backup drive against a working folder with the backup untouchable,
flip through matches with Space, dismiss false matches for good, and rename a mixed folder without
collisions or a separate batch per file type.

**Anti-goals:** a locked or protected file chosen for removal by any path (rule, "select all",
invert, hand toggle); a collision fix the preview didn't show; a dismissed match that comes back
after a rename of an unrelated file; a Quick Look or compare view that downloads iCloud placeholders.

## 2. Features and decisions

### F2 Quick Look

- Space toggles the system Quick Look panel (`QLPreviewPanel`) for the selected rows of the file
  list, the rename preview, the duplicate results' comparison table and the compare sheet. Arrow
  keys in the panel move through those rows. Also a "Quick Look" context-menu item.
- AppKit bridge: a small responder (an `NSView` in the hierarchy that accepts first responder and
  implements `acceptsPreviewPanelControl` / `beginPreviewPanelControl` / `endPreviewPanelControl`
  and the data source) fed with the current URLs. Builder's call how it is hosted.
- Cloud placeholders are left out of the items shown (no download); if all selected are
  placeholders, nothing opens and the status bar says why.

### F3 Library and volume guards

- **Sealed packages** gain Lightroom Classic and Capture One: `lrdata`, `lrlibrary`, `cocatalog`,
  `cosessiondb` added to `ProtectedPaths.sealedPackageExtensions` (contents of these are never
  changed). `.lrcat` is a plain file and is not sealed.
- **Locked in the UI:** any file that `ProtectedPaths` denies (sealed package contents or a deny
  rule) is shown with a lock in the results and the comparison, and is never selected by rules,
  "select all", invert or its toggle (the toggle is disabled with a tooltip saying which rule).
  The removal summary's existing "blocked" check stays as the last line of defence.
- **No-Trash volumes:** before removal, the summary checks each file's volume for a Trash
  (`FileManager.url(for: .trashDirectory, in: .userDomainMask, appropriateFor:create: false)`,
  cached per volume, off the main actor). Files on such volumes are listed in a banner: "This drive
  has no Trash. These files can only be deleted permanently and can't be restored from History."
  Move to Trash then skips them (reported per file, as today); Delete Permanently remains the only
  way, through its existing separate action.

### F5 Name collisions

- A pipeline-level setting `collisions: CollisionPolicy` (saved with the pipeline and presets,
  decoding missing as `.report`): `.report` (today's behaviour, the default), `.parenthesised`
  ("name (2)"), `.underscore` ("name_2"), `.letter` ("name (b)").
- Applied after all steps, in the engine, before validation's final check: within each folder,
  proposals whose new names clash (case and Unicode as the validator compares them) with each other
  or with an existing file that isn't changing get a distinguisher before the extension. The first
  in the pipeline's sort order keeps its name unless the name is taken by a file outside the batch;
  the rest get 2, 3, … (b, c, …), skipping any value that would itself clash. Folders get it at the
  end of the name.
- The preview marks the added part distinctly and the row says why ("Same name as “x.jpg”; added
  (2)"). The confirmed plan is exactly what was previewed (existing rule).
- UI: a picker under the step list, "If names collide: Show as a problem / Add (2) / Add _2 /
  Add (b)".

### F6 Folder A vs B, and folder locks

- In the duplicate setup's folder list each folder has a lock toggle ("Keep everything here"): its
  files are never chosen for removal and the keeper rule prefers them. Locks are per search setup,
  remembered with the folder list for the session (not saved to disk).
- A switch "Only matches between folders" (shown when there are two or more folders): after the
  scan, groups whose files all sit under the same chosen folder are dropped, and heuristic pairs
  inside one folder are dropped before grouping. A file belongs to the deepest chosen folder that
  contains it (folders inside folders are allowed).
- Selection: `Selection` takes a `locked: (URL) -> Bool` (locked folders, plus F3's protected
  files). Locked files are never in `toRemove`/`inverted`; if every file of a group is locked,
  nothing is chosen. The keeper is chosen among locked files first when there are any.
- Results: a lock badge on locked files; the path is shown with the chosen folder's name first
  ("Backup ▸ 2019/IMG_1.jpg") when "between folders" is on.

### F7 "Not a duplicate"

- From a group: "Not Duplicates" dismisses the whole group; per file: "Not a Duplicate of the
  Others". Stored as unordered pairs of file paths (standardized), in Settings (JSON in user
  defaults like the other settings), at most 50,000 pairs; oldest dropped past that.
- Applied in the engine after grouping: a group is re-split by connected components over its pairs
  minus ignored ones (identical groups: all pairs of their files). Groups left with one file
  disappear. Paths, not hashes: a renamed or moved file shows again, which is the safe direction.
- Settings → Duplicates: a list of ignored pairs (both names and folders), remove selected, remove
  all. The results' summary says "N matches hidden because you marked them as not duplicates".

### F11 Per-step conditions

- Every step gets an optional `condition: StepCondition?` (decoding missing as nil): match `all` or
  `any` of up to 5 criteria, each with a "not": kind (FileKind), extension (list), name contains
  (text, case-insensitive), name matches regex (compiled once per run, same limits as regex steps),
  size range (bytes, either end open), is a folder. Evaluated against the *original* item (name,
  extension, size, kind), so earlier steps don't change which files a step applies to.
- A step whose condition doesn't match leaves the text as it is. Numbering in a conditional step
  counts only matching files (its own counter, in the pipeline's sort order, per folder if set).
- Step editor: a "Only for files that…" disclosure under each step; the step list shows a filter
  icon on steps with a condition. Presets carry conditions; import validates them like other ranges.

### F15 Numbering

- `NumberOptions` gains `style`: decimal (today), lower/upper letters (a…z, aa…; numbering from
  `start` mapped so 1 → a), lower/upper Roman (1…3999; outside that falls back to decimal with a
  warning), lower/upper hex. Padding applies to decimal and hex only.
- `repeatEach` (1…1000, default 1): 1,1,2,2… ; `restartAfter` (0 = never, else 1…100,000): after N
  values, back to `start`.
- New step `renumber(RenumberOptions)`: finds the n-th run of digits in the target (1…6, or the
  last), adds `amount` (−1,000,000…1,000,000), keeps the original digit count as minimum padding;
  a result below zero leaves the name unchanged with a warning.
- All new values are covered by `StepLimits` and preset validation.

### F17 Compare sheet

- "Compare" button in the comparison view (and ⌘Y-free shortcut: builder's call) opens a sheet over
  the main window for the selected group: up to 4 files side by side (the chosen rows, or the first
  four with the keeper first). Images render with shared zoom (fit, 100 %, zoom in/out) and shared
  pan; other kinds show their Quick Look thumbnail (`QLThumbnailGenerator`) at a large size.
  Placeholders show "In iCloud, not downloaded".
- Below, a details table, one column per file: size, dimensions, created, modified, capture date,
  camera, lens if known, folder. Cells that differ from the keeper's are highlighted; identical
  rows can be hidden ("Show only differences", on by default).
- Each column has the remove toggle and the lock state, consistent with the main view; Space opens
  Quick Look for the focused column's file.
- Images are decoded off the main actor and downsampled to the sheet's pixel size (ImageIO), never
  full-size into memory for large RAWs.

## 3. Approaches considered

- **A vs B:** fixed reference folder (dupeGuru) vs between-folders only vs per-folder locks plus a
  between-folders switch. Chosen: locks plus the switch, which covers both A-vs-B and "this drive is
  the master" with one idea.
- **Collisions:** automatic by default vs an option off by default. Chosen: off by default, so no
  name changes that no step asked for unless the user turns it on.
- **Compare:** inside the group pane vs a sheet. Chosen: a sheet, which gives images room.
- **Ignore list key:** content hashes vs paths. Paths: heuristic groups have no full hash, and a
  moved file reappearing is the safe failure.
- **Conditions:** evaluated on the original file vs the name as it is at that step. Original: the
  user reasons about "JPEGs" and "files over 10 MB", not intermediate names.

## 4. Constraints

Engines stay free of SwiftUI/AppKit (Quick Look and image drawing live in the app). Every new
setting decodes from older saved data with defaults. Every new engine behaviour is test-first.
No file is changed without the preview/summary. Strings in English; UI text follows the existing
voice. README, CHANGELOG ("Unreleased") and the sample-files script are updated with each feature.

## 5. Left to the builder

File and type names beyond those above; the Quick Look bridge's hosting; exact layout of the
compare sheet and the condition editor; the compare shortcut; the cache for Trash checks.

## 6. Calls made after the builder review

The user asked for the work to go ahead without waiting, so these were settled by the builder
(each is a call, not something the user chose):

1. **F5 runs in the `Validator`, not the pipeline.** `Validator.validate` gains
   `collisions: CollisionPolicy` (default `.report`). Only the validator knows the folder contents,
   case sensitivity and later rejections. In each round, collisions among the proposals still `.ok`
   are resolved first, always starting from the pipeline's name (so the result is deterministic),
   then the round's problems are checked; a rejection starts another round, which resolves again.
   A resolved proposal records the added text (`RenameProposal.distinguisher`) for the preview.
2. **Renaming selected rows only** re-resolves for that subset (`RenamerModel.plan(selectedOnly:)`
   already validates the subset again); the confirmation sheet shows the resulting names, and the
   executor renames exactly that plan.
3. **F7 is stored in a JSON file** in the app's Application Support folder
   (`ignored-matches.json`), not user defaults (too large for preferences), written through
   FileCore, size-checked on load (at most 50,000 pairs; a larger or damaged file is ignored and
   reported once).
4. **F11 counters:** in a step with a condition, both its Number options and `{counter}` in its
   template count only the matching files (in the pipeline's sort order, per folder when set).
5. **F6 "Only matches between folders" is a results filter**, like the minimum score: no new
   search. Heuristic groups are re-split without their within-folder pairs (as `removing` does).
   **Locking a folder after a search** takes its files out of the selection at once; unlocking
   chooses nothing new; "Apply Rules" applies the rules with the locks.
6. **F17 highlights cells whose values aren't all the same** across the shown files, for every
   group kind (heuristic groups have no keeper). In identical groups the keeper's column is first.
7. **F7 dismissals:** "Not Duplicates" on a group ignores every pair in it; per file, every pair
   between that file and the rest, so it splits off. A new file that later matches both sides
   brings them back together, which is intended (it is a new match). The summary counts groups
   ("N groups hidden: marked as not duplicates").
8. **F15 out-of-range values:** letters need values ≥ 1 and Roman 1…3999; outside that the number
   is written in decimal with a warning. Hex writes negatives with a leading "-", like decimal.
