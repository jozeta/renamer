# renamer

A native macOS power renamer and duplicate finder for people who manage large file collections:
photos, video, documents, archives and source code.

**Version:** 0.1.0 · **Status:** early development (nothing below is usable yet; see the roadmap).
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
| 1. Foundation | App window, sidebar, status bar, Settings, About, folder scanning, file metadata (incl. EXIF), protected folders, app bundle script | planned |
| 2. Renamer | Rename steps, tokens, regex, numbering, live preview, safe execution with rollback, crash recovery, undo, History | planned |
| 3. Duplicate finder | Exact hashing with cache, name/metadata/fuzzy matching, explained scores, grouping, comparison view | planned |
| 4. File management | Selection rules, recommended keeper, live savings, Trash and restore, permanent delete | planned |
| 5. Advanced | Perceptual image hashing, saved presets, CSV/JSON reports, performance on 100k+ files | planned |

## Screenshots

<!-- Once the UI exists, show the screenshots in a grid with a caption under each (claude-shots
     --write renamer refreshes the images), e.g.:
<table>
  <tr>
    <td><img src="docs/main.png" alt="Main screen" width="400"><br>The main screen</td>
    <td><img src="docs/settings.png" alt="Settings" width="400"><br>Settings</td>
  </tr>
</table>
-->

## Requirements

macOS 14 or later, Apple Silicon or Intel. Building needs Xcode 16 or later (Swift 6).

## Installation

From source:

```sh
swift run                 # development: opens the app window
swift build -c release    # release build
```

A script that builds a universal `.app` bundle arrives in phase 1. The app is not sandboxed and is
signed ad hoc, so macOS asks for confirmation the first time it is opened on another Mac.

## Privacy and safety

- No network requests, no analytics.
- Nothing is renamed or removed without a preview or summary first; removal goes to the Trash by
  default, and permanent deletion is a separate, explicit action.
- System and application folders are protected by default (configurable).
- macOS privacy prompts (Desktop, Documents, external drives) are respected, never bypassed.
- Files in iCloud Drive or other cloud folders that aren't downloaded are never downloaded by a
  scan; they are compared by name and metadata only.

## Configuration

(Every setting, what it does and its default, once there are any. Planned groups: General,
Renamer, Duplicates, Safety.)

## How to

(A short how-to for each main task, once the app does something.)

## Tests

```sh
swift test
swiftlint           # if installed (brew install swiftlint)
```

Tests only use generated files in temporary folders.

## License

MIT. See [LICENSE](LICENSE).
