# Changelog

All notable changes to renamer are listed here, newest first.

## Unreleased

## 0.2.2 (2026-12-22)

- The app has its own icon (`Resources/AppIcon.icns`). `./run-app.sh` builds the app and opens it with that icon.

## 0.2.1 (2026-12-07)

- Duplicates: a file row no longer keeps showing the previous file's thumbnail.
- `scripts/release.sh` builds a copy for other Macs: signed with Developer ID, notarized by Apple
  and stapled, packed as `dist/renamer-<version>.zip`.

## 0.2.0 (2026-12-07)

- Quick Look: Space, ⌘Y or Control-click → Quick Look previews the selected files in the file list
  and in duplicate groups, and follows the selection. Cloud files that aren't downloaded are never
  previewed.
- Duplicates: Compare… shows two to four files of a group side by side with one zoom and pan for all,
  and their details with the differences highlighted.
- Duplicates: lock a search folder so nothing in it is removed; files in protected folders and in
  Lightroom and Capture One libraries are locked too, and the kept file comes from a locked folder
  first.
- Duplicates: Between folders only shows just the matches between different search folders, without
  a new search.
- Duplicates: Not Duplicates hides a group (or one file of it) now and in later searches; Settings →
  Duplicates lists them to show again.
- Duplicates: the removal summary warns when a drive has no Trash.
- Rename steps: Only for some files (kind, extensions, name contains or matches, size, folder; all
  or any, each negatable). Numbers in a conditional step count only its files.
- Renamer: If names collide can add (2), _2 or (b) to the second and later files with the same name
  (off by default); the added text is marked in the preview.
- Number step: styles a b c, A B C, i ii iii, I II III and hex; the same number for every N files;
  start again after N numbers. New Renumber step changes a number already in the name.

- New rename steps: Insert Date (created, modified, EXIF taken or now, in a chosen or custom
  format), Insert Folder Name, Insert Random Number, Insert GUID, Insert File Info (size, image
  size, camera model, kind), Pad Numbers, Remove by Kind (digits, punctuation, symbols, emoji,
  spaces), Shorten and Change Extension. Random values stay put while editing; New Random Values
  rolls new ones.
- More case styles: Smart Title Case, First letter capital, camelCase, PascalCase, snake_case,
  kebab-case, SCREAMING_SNAKE_CASE and rAnDoM cAsE.
- Duplicates: one progress bar for the whole search, with its stage ("2 of 5"), the files done and
  the time left.
- Duplicates: search only some kinds of file (images, videos, audio, documents, archives, other)
  or extensions, and filter the results by kind without a new search.
- Duplicates: only files chosen in the groups shown are removed; files chosen in groups a filter
  hides stay, and the bar says how many.
- Fixed: the app used a full processor core while idle, which made it slow and kept the window and
  the divider from staying where they were dragged. Both now resize freely, and the side panes can
  be made wider (up to 720 points).
- `scripts/make-test-files.swift` builds a folder of sample files for every rename and duplicate
  scenario, to try the app on safely.
- Visually similar images: Duplicates finds pictures that show the same thing (resized,
  recompressed, turned) by perceptual hash (pHash, dHash or aHash), as their own group kind with a
  Visually Similar filter. Scores go up to 99 and name the bits that differ and any difference in
  resolution. Settings → Duplicates: Similar images, Bits that may differ (8), Look-alike images
  (92). Image hashes are cached; images in the cloud that aren't downloaded are left out, and so
  are image types that can't be decoded (such as SVG). Each image is paired with at most its 50 most
  alike images, with a note when that limit was reached, so thousands of look-alikes don't fill
  memory with pairs (finding them still takes longer the more alike images there are).
- Presets: save the steps under a name, apply them (renamer asks first when the current steps
  aren't saved), rename, delete, import and export them. Imported files are checked before use:
  size, format and version, text lengths, number ranges and regular expressions; steps that would
  fail those checks (an unfinished regular expression) can't be saved until they're fixed.
- History keeps failed renames and failed undos whatever the retention setting, since they say
  where any file left behind is, together with their whole undo chain (their undos, the rename an
  undo undid, and undos of undos); failed or interrupted removals age out like finished ones.
- Likely-related files that also look alike are shown once, as visually similar, when that group
  scores at least as high; a strong name match isn't hidden behind a weaker look-alike group. An
  exact copy of a look-alike isn't compared as an image, so its name match is still shown.
- When the history can't be saved after a removal, the message names the files, and a trashed file
  the Trash renamed also by its name there.
- Steps that share an id (from damaged settings) get new ids when loaded, so each keeps its own
  settings.
- A regular expression that takes too long on a name (one that backtracks without end, typed or
  from a shared preset) is stopped after a quarter of a second, and the preview names the step
  and the file instead of hanging.
- Export Report saves the duplicate groups shown as CSV (UTF-8, spreadsheet-safe: cells that would
  run as formulas are made text) or JSON, with scores, explanations, the file kept and the files
  chosen.
- Much faster with large collections (100,000 files): scanning 9 s instead of 15, preview and
  checks under 3 s instead of 11, duplicate search 18 s instead of 78, and far less memory. The
  window stays responsive while a large list is scanned and previewed.
- Duplicates (⌘2): search folders, drives or the Renamer list for identical files (size, then
  partial, then full SHA-256; SHA-1 and MD5 for compatibility) and likely-related files (names,
  sizes, dates, photo details). Every group has a 0–100 score with its evidence; only identical
  content scores 100. A comparison view shows each file and every pair's points.
- A hash cache, so unchanged files aren't read again; cloud files that aren't downloaded are never
  downloaded.
- Settings → Duplicates: hash, what is compared, smallest file, empty files, files read at once and
  the scoring points.
- ⌘1, ⌘2 and ⌘3 switch between Renamer, Duplicates and History.
- Removing duplicates: rules choose every file but one in each identical group (keep the oldest,
  newest, largest, smallest, shortest path, or the one in a preferred folder); likely-related
  groups only when you ask. Move to Trash… (⌘⌫) after a summary of every file; Delete
  Permanently… as a separate action with its own confirmation; Restore… from History. Each file is
  checked again just before it goes, and every removal is journaled as it happens.
- The status bar now sits under the content instead of covering its last row.
- Changing which file to keep chooses again in identical groups, so the file marked to keep is
  never left chosen for removal.
- Removing a file from a likely-related group splits the group when the files left are no longer
  linked, and each part keeps only the scores of pairs that are still there.
- History counts what an operation did ("Moved 2 of 3 files to the Trash"); an operation that
  removed or restored nothing shows Failed; a restore that stopped half way still marks the files
  that came back.
- An undo refused because a file changed since it was planned now says so, instead of nothing.
- The Duplicates menu items are disabled outside the Duplicates section, so ⌘⌫ works in text
  fields again; no new search starts while files are being removed.
- A rename that failed part-way can be undone (History, or ⌥⌘Z) for the items left at their new
  names.
- Undo is all or nothing: if a file is gone or was replaced or saved over after the undo was shown,
  nothing moves and that file is named. Undo and crash recovery also work after a drive is plugged
  in again.
- Regex replacements: `${name}` ignores parentheses in `\Q…\E` and nested sets, and is refused
  (use the group's number) when the expression has comments the name can't be matched through.
- Duplicates skip symlinks and packages (apps, photo libraries); the hash cache waits for a busy
  database instead of starting over, and keeps the hashes of drives that aren't plugged in.
- Renamer: a pipeline of rename steps (text, case, regex, numbering, template) with a live preview
  that strikes through removed text and highlights added text, and an All / Changed / Problems
  filter. The pipeline is remembered between launches.
- Tokens for templates and inserted text: name, filename, extension, folder, counter, file dates,
  now, date parts and EXIF date and camera, with optional formats.
- Checks before renaming: duplicate new names (ignoring case and Unicode form where the volume
  does), names already in the folder, invalid names, protected folders, and a folder renamed with
  its own contents. Warnings for hidden names and `:`.
- Rename All (⌘R) and Rename Selected (⇧⌘R) with a confirmation listing every change and every
  skipped row with its reason.
- Safe renaming in two phases through temporary names (swaps and cycles work), journaled to disk
  before each move, with every item put back if any move fails.
- History of every rename and undo; Undo (⌥⌘Z or in History) previews what would go back first.
- Recovery after a crash in the middle of a rename: roll back or finish, at the next start.
- Settings → Renamer: number digits, default date format, numbering order, history retention.
- Main window with a sidebar, a sortable file list, an inspector and a status bar.
- Add files and folders by dropping them on the window or Dock icon, with Add Files… (⌘O) or
  Finder's Open With; folders are scanned in the background with progress and Cancel.
- File details: size, dates, kind, and for images the capture date, camera and dimensions.
- Protected folders (system and app folders by default, iCloud Drive and cloud folders allowed),
  editable in Settings → Safety.
- Scanning settings: subfolders, hidden files, packages, symbolic links, folders as items, and
  what counts as the extension.
- About window with the version.
- `scripts/build-app.sh` builds a universal (Apple Silicon + Intel) app bundle.

## 0.1.0 (2026-12-03)

- Project created.
