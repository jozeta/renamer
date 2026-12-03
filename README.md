# renamer

A native macOS power renamer and duplicate finder for people who manage large file collections:
photos, video, documents, archives and source code.

**Version:** 0.1.0 · **Status:** early development. Phase 1 (adding and inspecting files) works;
renaming and duplicate finding are being built (see the roadmap).
Started 2026-12-03.

## What it will do

- **Renamer:** build a pipeline of rename steps (replace, insert, remove, case, trim, diacritics,
  regex with capture groups, numbering, dates and tokens like
  `{created:yyyy-MM-dd}_{parent}_{counter:000}_{name}`), see a live preview that highlights every
  change and every problem (collisions, invalid names, protected folders) before anything is
  touched, then rename safely with rollback and undo.
- **Duplicates:** scan folders and drives for identical files (SHA-256, with a size filter and a
  hash cache) and for *likely related* files (similar names, metadata, visually similar images).
  Every match gets a 0–100 score that explains itself; only identical content scores 100.
  Remove duplicates by moving them to the Trash (default) with a full summary first.
- **History:** every operation is logged; renames can be undone and trashed files restored.

Native SwiftUI and AppKit, no third-party code, no network access.

## What's new

### 0.1.0

- Project created and the design agreed
  ([design](docs/superpowers/specs/2026-12-03-renamer-design.md)). Older versions are listed in
  [CHANGELOG.md](CHANGELOG.md).

## Roadmap

| Phase | Contents | Status |
|---|---|---|
| 1. Foundation | App window, sidebar, status bar, Settings, About, folder scanning, file metadata (incl. EXIF), protected folders, app bundle script | done (unreleased) |
| 2. Renamer | Rename steps, tokens, regex, numbering, live preview, safe execution with rollback, crash recovery, undo, History | planned |
| 3. Duplicate finder | Exact hashing with cache, name/metadata/fuzzy matching, explained scores, grouping, comparison view | planned |
| 4. File management | Selection rules, recommended keeper, live savings, Trash and restore, permanent delete | planned |
| 5. Advanced | Perceptual image hashing, saved presets, CSV/JSON reports, performance on 100k+ files | planned |

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/files-dark.png" alt="File list in dark mode" width="420"><br>The file list: extensions such as tar.gz kept whole, links and read-only files marked</td>
    <td><img src="docs/screenshots/files-light.png" alt="File list in light mode" width="420"><br>The same list in light mode</td>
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

Settings (⌘,) has these options; Reset to defaults is at the bottom of Scanning.

**Scanning** (used when a folder is added)

| Setting | Default | What it does |
|---|---|---|
| Scan subfolders | on | Adds files in all folders below the one you add. |
| Include hidden files | off | Also adds files and folders whose names start with a dot. |
| Look inside packages | off | Off: apps, Photos libraries and other packages are one item. On: their contents are listed. The contents of apps and Photos, Music and TV libraries stay protected; other packages follow the protected-folder rules. |
| Follow symbolic links | off | Off: links are listed as links. On: the folders and files they point to are scanned (each only once). |
| Add folders as items | off | Lists the subfolders themselves too, so they can be renamed. |
| Extension | Last part (tar.gz as one) | What counts as the extension: the last part (with `tar.gz`, `tar.bz2`, `tar.xz`, `tar.zst` kept whole), always only the last part, or everything after the first dot. |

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
