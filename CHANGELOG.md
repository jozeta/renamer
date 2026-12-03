# Changelog

All notable changes to renamer are listed here, newest first.

## Unreleased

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
