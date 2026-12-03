# renamer

A native macOS power renamer and duplicate finder for people who manage large file collections:
photos, video, documents, archives and source code.

**Version:** 0.1.0 · **Status:** early development. Adding files, the Renamer, History, finding
duplicates and removing them work; visually similar images and presets come next (see the roadmap).
Started 2026-12-03.

## What it does

- **Renamer:** build a pipeline of rename steps (replace, insert, remove, case, trim, accents,
  Unicode normalization, regex with capture groups, numbering, dates, EXIF and tokens like
  `{created:yyyy-MM-dd}_{parent}_{counter:000}_{name}`), see a live preview that highlights every
  change and every problem (collisions, invalid names, protected folders) before anything is
  touched, then rename safely: two-phase, journaled, rolled back on any failure, undoable.
- **History:** every rename, undo, removal and restore is recorded with each file's old and new
  name or where it went. Undo shows
  what would go back before anything moves. If renamer stops in the middle of a rename (a crash,
  a power cut), it offers to roll back or finish the next time it starts.
- **Duplicates:** search folders and drives for identical files (SHA-256, with a size filter and
  a hash cache) and for *likely related* files (similar names, sizes, dates and photo details).
  Every group gets a 0–100 score that explains itself point by point; only identical content
  scores 100. A search never moves or deletes anything. Then choose which copies to remove: rules
  pick a file to keep in every identical group, you change what you like, and the chosen files go
  to the Trash after a full summary. Restore them from History. (Coming next: visually similar
  images.)

Native SwiftUI and AppKit, no third-party code, no network access.

## What's new

### 0.1.0 (in development)

- The Renamer: 17 kinds of rename steps, tokens and templates, a live preview with highlighted
  changes, collision and validity checks, and a confirmation listing every change.
- Safe renaming: every item first gets a temporary name, then its new name, so swaps and cycles
  work; any failure puts every item back. Every step is written to a journal on disk first.
- History with undo, and recovery of an interrupted rename at the next start.
- Duplicates: identical files by size and hash (SHA-256, or SHA-1/MD5 for compatibility) with a
  hash cache, and likely-related files by name and details, each scored with its evidence.
- Removing duplicates: rules for which file to keep (oldest, newest, largest, smallest, shortest
  path, a preferred folder), a summary of every file first, Move to Trash, a separate Delete
  Permanently, and Restore from History.
- Adding files and folders by drop, ⌘O or Finder; file details; protected folders.

The [design](docs/superpowers/specs/2026-12-03-renamer-design.md) describes the whole app. Older
versions are listed in [CHANGELOG.md](CHANGELOG.md).

## Roadmap

| Phase | Contents | Status |
|---|---|---|
| 1. Foundation | App window, sidebar, status bar, Settings, About, folder scanning, file metadata (incl. EXIF), protected folders, app bundle script | done (unreleased) |
| 2. Renamer | Rename steps, tokens, regex, numbering, live preview, safe execution with rollback, crash recovery, undo, History | done (unreleased) |
| 3. Duplicate finder | Exact hashing with cache, name/metadata/fuzzy matching, explained scores, grouping, comparison view | done (unreleased) |
| 4. File management | Selection rules, recommended keeper, live savings, Trash and restore, permanent delete | done (unreleased) |
| 5. Advanced | Perceptual image hashing, saved presets, CSV/JSON reports, performance on 100k+ files | planned |

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/renamer-dark.png" alt="Renamer with a six-step pipeline and live preview, dark mode" width="420"><br>The Renamer: steps on the left, the live preview on the right with removed text struck through and added text highlighted</td>
    <td><img src="docs/screenshots/renamer-light.png" alt="Renamer in light mode" width="420"><br>The same pipeline in light mode</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/rename-confirm.png" alt="Rename confirmation sheet" width="420"><br>Before anything moves: every change, and every row left out with its reason</td>
    <td><img src="docs/screenshots/history.png" alt="History section" width="420"><br>History: every rename and undo, with each file's old and new name</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/recovery.png" alt="Banner offering to roll back an interrupted rename" width="420"><br>After a crash mid-rename: roll back (recommended) or finish</td>
    <td><img src="docs/screenshots/settings-renamer.png" alt="Renamer settings" width="300"><br>Settings → Renamer: number digits, date format, numbering order, history</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/duplicates-dark.png" alt="Duplicates results with a likely-related group and its evidence" width="420"><br>Duplicates: groups with their scores, and for the selected group every pair with the points behind its score</td>
    <td><img src="docs/screenshots/duplicates-light.png" alt="An identical group in light mode" width="420"><br>An identical group: same hash, score 100, and how much keeping one copy would free</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-duplicates.png" alt="Duplicates settings" width="300"><br>Settings → Duplicates: what is compared, and the points per signal</td>
    <td></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/duplicates-choose.png" alt="Choosing which copies to remove" width="420"><br>Choosing what to remove: every file but the one the rules keep (green seal) is ticked in identical groups</td>
    <td><img src="docs/screenshots/remove-confirm.png" alt="The summary before moving files to the Trash" width="420"><br>The summary before anything moves: every file with its full path, and the space freed</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/delete-permanently.png" alt="The permanent delete confirmation" width="420"><br>Delete Permanently: a separate action that needs its own checkbox</td>
    <td><img src="docs/screenshots/history-removals.png" alt="Removals in History" width="420"><br>History: each removal and restore, and where every file is now</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-scanning.png" alt="Scanning settings" width="420"><br>Settings → Scanning: what a folder scan includes</td>
    <td><img src="docs/screenshots/settings-safety.png" alt="Protected folders settings" width="420"><br>Settings → Safety: protected folders, most specific entry wins</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/about.png" alt="About window" width="300"><br>About, with the version and what's new</td>
    <td></td>
  </tr>
</table>

## Requirements

macOS 14 or later, Apple Silicon or Intel. Building needs Xcode 16 or later (Swift 6).

## Installation

From source:

```sh
scripts/build-app.sh            # builds dist/renamer.app (universal: Apple Silicon + Intel)
scripts/build-app.sh --native   # faster: this Mac's architecture only
open dist/renamer.app
```

Copy `dist/renamer.app` to `/Applications` to keep it. The app is not sandboxed and is signed ad
hoc (not notarized), so on another Mac, macOS asks for confirmation the first time it is opened
(Control-click → Open).

For development, `swift run` opens the app straight from the build.

## Privacy and safety

- No network requests, no analytics.
- Nothing is renamed or removed without a preview or summary first; removal goes to the Trash by
  default, and permanent deletion is a separate, explicit action.
- System and application folders are protected by default (configurable).
- macOS privacy prompts (Desktop, Documents, external drives) are respected, never bypassed.
- Files in iCloud Drive or other cloud folders that aren't downloaded are never downloaded by a
  scan; they are compared by name and metadata only.

## Configuration

Settings (⌘,) has these options; Reset to defaults (at the bottom of Scanning and of Renamer)
puts them all back.

**Scanning** (used when a folder is added)

| Setting | Default | What it does |
|---|---|---|
| Scan subfolders | on | Adds files in all folders below the one you add. |
| Include hidden files | off | Also adds files and folders whose names start with a dot. |
| Look inside packages | off | Off: apps, Photos libraries and other packages are one item. On: their contents are listed. The contents of apps and Photos, Music and TV libraries stay protected; other packages follow the protected-folder rules. |
| Follow symbolic links | off | Off: links are listed as links. On: the folders and files they point to are scanned (each only once). |
| Add folders as items | off | Lists the subfolders themselves too, so they can be renamed. |
| Extension | Last part (tar.gz as one) | What counts as the extension: the last part (with `tar.gz`, `tar.bz2`, `tar.xz`, `tar.zst` kept whole), always only the last part, or everything after the first dot. |

**Renamer**

| Setting | Default | What it does |
|---|---|---|
| Number digits | 3 (001) | Digits for a new Number step and for `{counter}` without its own format. 1–10. |
| Date format | `yyyy-MM-dd` | Format for `{created}`, `{modified}`, `{accessed}`, `{date}`, `{now}` and `{exif.date}` without their own. Unicode date patterns (`yyyy` year, `MM` month, `dd` day, `HH` hour, `mm` minute, `ss` second); `/` and `:` are not allowed in filenames. Only a usable format is saved. |
| Number in order of | Name (2 before 10) | The numbering order of a new pipeline: name as Finder sorts it, exact name, created, modified, size, date taken (EXIF) or the order the files were added. Each pipeline can change it. |
| Keep history for | 90 days | Finished operations older than this are removed when renamer starts. Unfinished ones are always kept. |

The pipeline itself is remembered between launches.

**Duplicates**

| Setting | Default | What it does |
|---|---|---|
| Identical content | on, SHA-256 | Finds files with the same contents. SHA-1 and MD5 are offered only to match lists made by other tools. |
| Likely related | on | Also groups files with similar names and details (see Scores below). |
| Show from score | 50 | Likely-related groups scoring less are hidden; the results screen can change it too. Identical groups always show. |
| Smallest file | Any size | Files smaller than this are left out (1 KB, 100 KB, 1 MB, 10 MB, 100 MB). |
| Empty files | on | Lists zero-byte files as their own group. |
| Files read at once | 4 | 1–16. More is faster on SSDs; 1–2 suits hard drives and network volumes. |
| Scoring | see Scores | Points per signal: same name 60, similar name 50, name threshold 85 %, same size 35, similar size 10, same type 5, modified together 10, same image size 10, taken together 20. |

**Safety**

| Setting | Default | What it does |
|---|---|---|
| Protected folders | Protect `/System`, `/Library`, `/usr`, `/bin`, `/sbin`, `/private`, `/Applications`, `~/Library`; allow `~/Library/Mobile Documents` (iCloud Drive) and `~/Library/CloudStorage` (Dropbox, OneDrive …) | Nothing inside a protected folder can be renamed or removed. The most specific entry wins. The contents of apps and Photos/Music/TV libraries are always protected. |

Note that `/private` includes `/tmp` and `/var`: files there show as protected unless you allow
that folder.

## How to

**Add files.** Drop files or folders on the window or the Dock icon, use Add Files… (⌘O), or
Control-click a folder in Finder → Open With → renamer. Folders are scanned with the Scanning
settings; the status bar shows progress and a Cancel button. Adding the same file twice lists it
once.

**Inspect a file.** Select it and press ⌥⌘I (or the inspector button) for its folder, kind, size,
dates, and for images the dimensions, capture date and camera. The Status chips say whether a file
is protected (and by which entry), read-only, a link, or in iCloud but not downloaded.

**Remove rows.** Select rows and press Delete, or use the − button; Clear List empties the list.
This only changes the list: files on disk are never touched.

**Build new names.** Choose Add Step and pick a step; its settings appear below the list and the
preview updates as you type. Steps run top to bottom, each on the result of the one before. Each
step applies to the name (default), the extension, or the whole filename. Turn a step off with its
checkbox, duplicate or delete it with the row's buttons, and drag rows to reorder them.

| Group | Steps |
|---|---|
| Text | Replace Text, Insert Text (with tokens), Remove Text, Remove Characters (a range), Remove First / Last Characters, Trim Spaces, Collapse Repeated Spaces, Replace Spaces, Replace Characters, Remove Accents (å → a), Normalize Unicode (NFC / NFD) |
| Case | lowercase, UPPERCASE, Title Case, Sentence case, tOGGLE cASE |
| Regex | Regex Replace (`$1`, `${name}` in the replacement; first, last or all matches; ignore case, multiline), Regex Extract (keep the match or one group) |
| Numbering | Number: start, step, digits, before or after the name, separator, start again in each folder |
| Template | Replace the name with a template of tokens |

Regex examples:

| Pattern | Replace with | Before → after |
|---|---|---|
| `^(\d{4})(\d{2})(\d{2}) ` | `$1-$2-$3_` | `20240621 Beach` → `2024-06-21_Beach` |
| `(?<show>.+)\.S(?<s>\d+)E(?<e>\d+).*` | `${show} ${s}x${e}` | `Show.S01E02.1080p` → `Show 01x02` |
| `\s*\(\d+\)$` | (empty) | `report (2)` → `report` |
| `^(.+), (.+)$` | `$2 $1` | `Smith, Anna` → `Anna Smith` |

A regex step without a pattern does nothing yet; a pattern with a mistake shows the problem under
the field and marks every row until it is fixed.

**Tokens** (in Template and Insert Text). Dates take an optional format, e.g. `{created:yyyyMMdd}`.

| Token | Value |
|---|---|
| `{name}` | the name so far (after the steps above) |
| `{filename}`, `{ext}` | the original filename; its extension |
| `{parent}` | the folder's name |
| `{counter}`, `{counter:00000}` | position in the numbering order, padded to the number of zeros |
| `{created}`, `{modified}`, `{accessed}` | file dates |
| `{date}`, `{time}`, `{now}` | now (time is `HH-mm-ss`) |
| `{year}` `{month}` `{day}` `{hour}` `{minute}` `{second}` | parts of the creation date |
| `{exif.date}`, `{exif.camera}`, `{exif.model}` | date taken and camera, for images on this Mac |
| `{{`, `}}` | a literal brace |

A value that is missing (an image without EXIF) is left empty and the row gets a warning.

**Read the preview.** Original shows removed text struck through in red; New Name shows added
text in the accent colour. Show: All, Changed, or Problems (rows that can't be renamed or have a
warning). The Status column says why a row can't be renamed; hover it for the full reason. A row
can't be renamed when its new name is the same as another row's or as a file already in the
folder (case and Unicode form count as equal on Mac volumes that ignore case), is empty, contains
`/`, is longer than 255 bytes, is in a protected folder, or when a folder and something inside it
are in the same batch. Warnings: names starting with a dot (hidden) or containing `:` (shown as `/`
in Finder).

**Rename.** Rename All… (⌘R) or Rename Selected… (⇧⌘R) shows every change and every row that is
left out, with its reason. Rename moves every item to a temporary name first, then to its new
name, so swapping names (a ↔ b) and cycles work. If any move fails, every item goes back to its old
name and the reason is shown.

**Undo.** Undo Last Rename… (⌥⌘Z) or Undo… in History shows what would go back first. Items that
were moved or deleted since, replaced by a different file with the same name, or whose old name is now
taken by another file, are left as they are. What you confirm is exactly what moves: if one of those
items changed in the meantime, nothing moves and the reason is shown. An operation is undone once; an
undo can itself be undone. A rename that could only be partly put back (Needs attention) can be undone
too, for the items left at their new names.

**History.** Lists every rename and undo, newest first, with its state (Done, Rolled back, Needs
attention, Interrupted, Undone) and each file's old and new name. Stored as JSON in
`~/Library/Application Support/renamer/history`.

**After a crash.** If renamer stopped in the middle of a rename, a banner offers Roll Back
(recommended: every item back to its old name) or Finish (every item gets its new name). Show
Details lists where each item is now.

**Find duplicates.** Open Duplicates (⌘2). Choose Folders and add the folders or drives to search
(Add Folders…, or drop them), or search the files already in the Renamer list. Find Duplicates
compares sizes first, then reads the start and end of files of the same size, then whole files
only where those still match, so most files are never read in full. Hashes are cached in
`~/Library/Application Support/renamer/hash-cache.sqlite` and reused while a file is unchanged.
Cancel stops at once. Folder scans follow Settings → Scanning (subfolders, hidden files, packages).

**Read the results.** Groups are listed with their score, file count, size and, for identical
groups, how much keeping one copy would free ("up to": APFS clones already share storage). Show
All, Identical or Likely Related, and set the lowest score shown. Select a group to see its files
(with thumbnails for images on this Mac), the shared hash, and for likely-related groups every pair
with each point of its score. Double-click a file, or Control-click → Show in Finder. Notes lists
files that couldn't be read and other limits. A search changes nothing on disk.

**Scores.** A score is how much evidence there is, not a probability.

| Score | Category | Meaning |
|---|---|---|
| 100 | Exact | Identical content: the same full hash. Nothing else scores 100. |
| 90–99 | Very high | e.g. the same name apart from " (1)" or " copy" and the same size |
| 75–89 | High | e.g. a similar name and a similar size |
| 50–74 | Possible | e.g. a similar name only |
| below 50 | Low | not shown by default |

Likely-related scores add up points (Settings → Duplicates → Scoring) and stop at 99. Names that
differ only in their numbers (IMG_0001 and IMG_0002, Chapter 1 and Chapter 2) are a series, not
similar. A group's score is its least similar pair, so a weak link is never hidden. Hard links (one
file under two names) are one file, not duplicates; symlinks and packages (apps, photo libraries)
are not compared. Files in iCloud or another cloud folder that
aren't downloaded are never downloaded: they are compared by name and details only.

**Choose what to remove.** After a search, every identical group has all its files but one
ticked in the Remove column; the green seal marks the file kept. Which one is kept is set in the
bar under the results: *Keep* the oldest (the default), newest, largest, smallest or shortest path,
and *Prefer Folder…* to keep the file inside a folder you choose first when a group has one there
(the chip shows it; ✕ removes it). Changing either chooses again in every identical group;
Apply to Identical Groups does the same after you have ticked files by hand.
Tick or untick any file; Invert swaps a group's choice; Clear unticks everything. Likely-related
groups are never ticked for you, because their files aren't proven copies: use Apply Rules to This
Group, or tick files yourself. The bar shows how many files are chosen and up to how much space
that frees. The rules are remembered.

**Move to the Trash.** Move to Trash… (⌘⌫) shows a summary first: every file with its full path and
size, files that aren't identical copies under "Not identical, chosen by you", files in protected
folders that can't be removed and why, and the space freed. If every file of a group is ticked,
you confirm that separately. Each file is checked again just before it goes: one that was changed,
replaced or removed since the search is left alone and reported. A file is never deleted instead
when its volume has no Trash. Removed files leave the results and the Renamer list.

**Delete permanently.** More → Delete Permanently… (or Duplicates → Delete Chosen Files
Permanently…) skips the Trash. The summary needs a ticked "I understand these files can't be
restored" before the red button works. The deletion is listed in History, which says it can't be
undone.

**Restore from the Trash.** In History, select a "Moved … to the Trash" operation and choose
Restore…. It lists what goes back, and what can't: a file no longer in the Trash, or whose name has
been taken in its folder since (nothing is ever overwritten). Restored files show "Put back"; the
operation shows Restored, or Partly restored. If renamer stops in the middle of a removal, History
shows which files reached the Trash, and those can be restored the same way.

**Keyboard shortcuts.** ⌘1 Renamer · ⌘2 Duplicates · ⌘3 History · ⌘O add files · ⌘R rename all · ⇧⌘R rename selected · ⌥⌘Z undo last
rename · ⌘⌫ move chosen duplicates to the Trash · ⌥⌘I inspector · Delete remove rows from the list · ⌘, settings.

**When something can't be read.** The status bar shows "N could not be read"; click it for the
paths and reasons (usually permissions or macOS privacy settings).

## Tests

```sh
swift test
swiftlint           # if installed (brew install swiftlint)
```

Tests only use generated files in temporary folders.

## License

MIT. See [LICENSE](LICENSE).
