# Phase 1 – Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Swift 6 package with a tested `FileCore` (file items, metadata incl. EXIF, protected
paths, scanner, safe rename) and a native app window that adds files and folders, scans them with
progress and shows them in a table, plus Settings, About and a universal `.app` bundle script.

**Architecture:** `FileCore` is a UI-free library target; the `Renamer` executable target holds
SwiftUI/AppKit views and one `@MainActor` `FileListModel` that calls FileCore. The scaffold's
`RenamerCore` placeholder is removed.

**Tech Stack:** Swift 6 (tools 6.0, strict concurrency), SwiftUI + AppKit, Foundation, ImageIO,
UniformTypeIdentifiers, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-03-renamer-design.md` (sections 3, 4, 6.1, 6.5, 7, 10).

## Global Constraints

- macOS 14+, `swift-tools-version: 6.0`, Swift 6 language mode; no third-party dependencies.
- `FileCore` imports no SwiftUI/AppKit.
- No network requests. Tests use only temporary directories (`FileManager.default.temporaryDirectory`
  + UUID), removed in `tearDown`.
- UI strings English, in `Sources/Renamer/Resources/Localizable.xcstrings` (SwiftPM `resources:
  [.process("Resources")]`, `defaultLocalization: "en"`).
- Native look: `NavigationSplitView`, `Table`, system colours; Låda Glass only for `LGChip`,
  `LGStateView`, `LGAboutView`, `LGSettingsSection/Row/ResetRow`. Don't edit `LadaGlass.swift`.
- Only controls that work are shown. Phase 1 sidebar shows **Renamer** only (its file list);
  Duplicates and History appear in their phases.
- Version comes from `VERSION` (0.1.0 now).

## Review Focus

1. A folder with an unreadable subfolder (permissions 000): scan must finish, list the readable
   files and report the subfolder as a `ScanIssue` – test in Task 4.
2. Unicode names in NFD (macOS-decomposed `å`) and NFC must both survive scanning and keep their
   exact on-disk spelling – test in Task 1/4.
3. A symlink loop (`a/link -> a`) with "follow symlinks" on must not hang – test in Task 4.
4. Renaming onto an existing name that differs only in case on a case-insensitive volume
   (`photo.jpg` → `Photo.jpg`) must work, and onto a *different* existing file must refuse – test
   in Task 5.
5. Cancelling a scan of a large tree stops promptly and the UI returns to idle – test in Task 4
   (cancellation) and manual check in Task 6.

---

### Task 1: Package layout and `FileItem`

**Files:**
- Modify: `Package.swift`
- Delete: `Sources/RenamerCore/RenamerCore.swift`, `Tests/RenamerCoreTests/RenamerCoreTests.swift`
- Create: `Sources/FileCore/FileItem.swift`, `Sources/FileCore/NameParts.swift`
- Test: `Tests/FileCoreTests/NamePartsTests.swift`, `Tests/FileCoreTests/FileItemTests.swift`,
  `Tests/FileCoreTests/TempDir.swift` (helper)

**Interfaces:**
- Produces:
  - `public enum ExtensionPolicy: String, Codable, Sendable, CaseIterable { case lastWithCompound, lastOnly, afterFirstDot }`
  - `public struct NameParts: Equatable, Sendable { public let stem: String; public let ext: String }`
    with `public static func split(_ filename: String, policy: ExtensionPolicy) -> NameParts`.
    `ext` excludes the dot; compound list `["tar.gz","tar.bz2","tar.xz","tar.zst"]`
    (case-insensitive match, original case kept). A leading dot alone is not an extension
    (`.zshrc` → stem `.zshrc`, ext ``); a trailing dot gives ext ``.
  - `public struct FileItem: Identifiable, Hashable, Sendable` with `id: URL` (standardized file
    URL), `url`, `name`, `isDirectory`, `isPackage`, `isSymlink`, `isHidden`, `size: Int64`
    (0 for directories), `created: Date?`, `modified: Date?`, `accessed: Date?`,
    `contentType: UTType?`, `fileID: UInt64?` (`fileResourceIdentifier` → inode via
    `URLResourceValues`; use `fileIdentifier` key on macOS 14), `volumeID: String?`,
    `isReadable`, `isWritable`, `isCloudPlaceholder: Bool`, and
    `public func nameParts(_ policy: ExtensionPolicy = .lastWithCompound) -> NameParts`.
  - `public static func load(_ url: URL) throws -> FileItem` reading one `resourceValues(forKeys:)`
    call. `isCloudPlaceholder` = `ubiquitousItemDownloadingStatus` present and `!= .current`.
  - Test helper `final class TempDir { let url: URL; func file(_ path: String, bytes: Int = 0) -> URL; func dir(_ path: String) -> URL }`.

- [ ] **Step 1:** `Package.swift`: tools 6.0, `defaultLocalization: "en"`, targets `FileCore`,
  `Renamer` (executable, depends on FileCore, resources Resources), `FileCoreTests`,
  `RenamerTests` (depends on `Renamer`). Remove RenamerCore. Keep `.macOS(.v14)`.
- [ ] **Step 2: Failing tests** `NamePartsTests`: `photo.jpg`→(`photo`,`jpg`);
  `archive.tar.gz`→(`archive`,`tar.gz`) for `.lastWithCompound`, (`archive.tar`,`gz`) for
  `.lastOnly`; `photo.backup.jpg` with `.afterFirstDot`→(`photo`,`backup.jpg`); `.zshrc`→(`.zshrc`,``);
  `README`→(`README`,``); `x.TAR.GZ`→(`x`,`TAR.GZ`); `räksmörgås.txt` stays exact.
  `FileItemTests`: load a 10-byte file → size 10, not directory, name exact; load an NFD-named
  file (`"a\u{030A}.txt"`) → `name.unicodeScalars` equal to what `contentsOfDirectory` returns;
  a directory → `isDirectory`; a symlink → `isSymlink`; a `.hidden` file → `isHidden`.
- [ ] **Step 3:** run `swift test --filter FileCoreTests` → fails (no types).
- [ ] **Step 4:** implement.
- [ ] **Step 5:** `swift build && swift test` → pass. Update `Sources/Renamer/RenamerApp.swift`
  so it builds without `greeting` (temporary `Text("renamer")` is replaced in Task 6).
- [ ] **Step 6:** commit `Split the package into FileCore and the app; add FileItem and name parts`.

### Task 2: Image metadata (EXIF)

**Files:** Create `Sources/FileCore/ImageMetadata.swift`; Test `Tests/FileCoreTests/ImageMetadataTests.swift`

**Interfaces:**
- Produces: `public struct ImageMetadata: Equatable, Sendable { captureDate: Date?; cameraMake: String?; cameraModel: String?; pixelWidth: Int?; pixelHeight: Int? }`
  and `public enum ImageMetadataReader { public static func read(_ url: URL) -> ImageMetadata? }`
  (nil for non-images or placeholders; never throws). EXIF `DateTimeOriginal`
  (`yyyy:MM:dd HH:mm:ss`, `en_US_POSIX`, current time zone; `OffsetTimeOriginal` applied when
  present). Make/model from TIFF dictionary, trimmed.

- [ ] **Step 1: Failing tests:** write a 4×3 JPEG with `CGImageDestination` and properties
  (`DateTimeOriginal "2024:06:21 14:05:09"`, Make `"Canon "`, Model `"EOS R6"`) → read gives
  date components 2024-06-21 14:05:09, make `"Canon"`, model `"EOS R6"`, 4×3. A text file → nil.
  A PNG without EXIF → dates nil, size set.
- [ ] **Step 2:** run, fail. **Step 3:** implement with `CGImageSourceCreateWithURL` +
  `CGImageSourceCopyPropertiesAtIndex` (option `kCGImageSourceShouldCache: false`).
- [ ] **Step 4:** pass. **Step 5:** commit `Read EXIF capture date, camera and size`.

### Task 3: Protected paths

**Files:** Create `Sources/FileCore/ProtectedPaths.swift`; Test `Tests/FileCoreTests/ProtectedPathsTests.swift`

**Interfaces:**
- Produces:
  - `public struct PathRule: Codable, Hashable, Sendable { public enum Kind: String, Codable, Sendable { case allow, deny }; public var path: String; public var kind: Kind }` (`path` may start with `~`).
  - `public struct ProtectedPaths: Sendable { public init(rules: [PathRule], home: URL); public static func defaultRules() -> [PathRule]; public func protection(for url: URL) -> PathRule?; public func isProtected(_ url: URL) -> Bool }`
    — returns the matching rule with the **longest** path that is a component-wise prefix of the
    standardized, symlink-resolved URL (`/private/var` == `/var`); protected iff that rule is deny.
    Also protected (deny) when any ancestor component is a package directory whose extension is
    in `["photoslibrary", "app", "musiclibrary", "tvlibrary", "photolibrary", "aplibrary"]`.
  - Defaults per spec 10.2: deny `/System`, `/Library`, `/usr`, `/bin`, `/sbin`, `/private`,
    `/Applications`, `~/Library`; allow `~/Library/Mobile Documents`, `~/Library/CloudStorage`.

- [ ] **Step 1: Failing tests** (home injected as `/Users/test`): `/System/x` protected;
  `/Users/test/Library/Prefs/a` protected; `/Users/test/Library/Mobile Documents/com~apple~CloudDocs/a.txt`
  not; `/Users/test/Library/CloudStorage/Dropbox/a` not; `/Users/test/Pictures/a.jpg` not;
  `/Users/test/LibraryX/a` not (component prefix, not string prefix);
  `/Users/test/Pictures/Photos Library.photoslibrary/originals/a.heic` protected; `/Applications`
  itself protected; with `rules: []` a temp dir path is not protected.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add protected-path rules`.

### Task 4: Scanner

**Files:** Create `Sources/FileCore/ScanOptions.swift`, `Sources/FileCore/Scanner.swift`;
Test `Tests/FileCoreTests/ScannerTests.swift`

**Interfaces:**
- Consumes: `FileItem.load`, `NameParts`.
- Produces:
  - `public struct ScanOptions: Codable, Equatable, Sendable` with defaults: `recursive = true`,
    `maxDepth: Int? = nil` (root's children are depth 1), `includeHidden = false`,
    `followSymlinks = false`, `descendIntoPackages = false`, `includeExtensions: Set<String> = []`
    (empty = all; lowercase, no dot), `excludeExtensions: Set<String> = []`,
    `excludedFolders: [URL] = []`, `minSize: Int64? = nil`, `maxSize: Int64? = nil`,
    `includeFolders = false` (emit directories themselves as items).
  - `public struct ScanIssue: Sendable, Equatable { public let url: URL; public let message: String }`
  - `public struct ScanProgress: Sendable, Equatable { public var filesFound: Int; public var foldersVisited: Int; public var issues: Int; public var currentPath: String }`
  - `public enum ScanEvent: Sendable { case items([FileItem]); case issue(ScanIssue); case progress(ScanProgress); case finished(ScanProgress) }`
  - `public struct Scanner: Sendable { public init(options: ScanOptions); public func scan(_ roots: [URL]) -> AsyncStream<ScanEvent> }`
    — runs on a detached task, emits `items` in batches of ≤ 500, `progress` at most every 100 ms,
    ends with exactly one `finished`; stream termination (consumer cancels) cancels the task.
    A root that is a file is emitted as-is (subject to filters). Packages are emitted as one item
    unless `descendIntoPackages`. Symlinks: emitted as items (`isSymlink`) and not followed by
    default; when following, track visited `(volumeID, fileID)` of directories to break loops.
    Unreadable directories → `issue` with the `localizedDescription`, scan continues.
    Use `FileManager.enumerator(at:includingPropertiesForKeys:options:errorHandler:)` with
    `skipDescendants()` for depth, hidden, packages and excluded folders.

- [ ] **Step 1: Failing tests** (helper `collect(_ stream) async -> (items, issues, finished)`):
  - tree `a/1.jpg, a/b/2.JPG, a/b/c/3.txt, a/.h.jpg` → recursive finds 3 (hidden excluded),
    with `includeHidden` 4; `maxDepth: 1` → only `1.jpg`; `includeExtensions ["jpg"]` → 2 (case-insensitive);
    `excludedFolders [a/b]` → 1; `minSize 5` with sizes 0/10 → filters.
  - `x.app` dir with a file inside → one item `x.app` with `isPackage`; with `descendIntoPackages` → the inner file too.
  - symlink loop `a/loop -> a` with `followSymlinks` → finishes within 5 s, each real file once.
  - unreadable subfolder (`chmod 000`, restored in tearDown) → its sibling file found, one issue
    with that folder's URL, `finished` arrives.
  - NFD name round-trip: item URL's last path component equals the on-disk name.
  - cancellation: 20 000 empty files, start, cancel the consuming task after the first `items`
    event → `scan` task ends within 2 s (assert via an expectation on stream end).
  - exactly one `finished` event, last.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add the cancellable folder scanner`.

### Task 5: Safe rename operation

**Files:** Create `Sources/FileCore/FileOperations.swift`; Test `Tests/FileCoreTests/FileOperationsTests.swift`

**Interfaces:**
- Consumes: `ProtectedPaths`.
- Produces:
  - `public enum FileOperationError: Error, Equatable, Sendable { case protected(PathRule); case targetExists(URL); case sourceMissing(URL); case invalidName(String); case system(String) }`
    with `public var message: String` (English, for the UI).
  - `public actor FileOperations { public init(protected: ProtectedPaths, fileManager: FileManager = .default); public func rename(_ url: URL, to newName: String) -> Result<URL, FileOperationError> }`
    — same directory only. `newName` invalid if empty, contains `/` or NUL, or > 255 UTF-8 bytes.
    Refuses if source or target protected, source missing, or target exists and is **not the same
    file** (compare `fileID` + `volumeID`; that is the case-only rename case). Case-only rename on a
    case-insensitive volume goes through a temporary name `.renamer-<UUID>` in the same directory.
    Never overwrites.

- [ ] **Step 1: Failing tests:** rename `a.txt`→`b.txt` ok and content kept; onto existing `c.txt`
  → `.targetExists`, both files intact; `photo.jpg`→`Photo.jpg` → ok and directory listing shows
  exactly `Photo.jpg`; `"x/y"` → `.invalidName`; 256-byte name → `.invalidName`; missing source →
  `.sourceMissing`; with a deny rule on the temp dir → `.protected`.
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add a safe single-file rename`.

### Task 6: App shell and file list

**Files:**
- Create: `Sources/Renamer/AppVersion.swift`, `Sources/Renamer/Settings/AppSettings.swift`,
  `Sources/Renamer/Settings/SettingsView.swift`, `Sources/Renamer/Files/FileListModel.swift`,
  `Sources/Renamer/Files/FileListView.swift`, `Sources/Renamer/MainWindow.swift`,
  `Sources/Renamer/StatusBar.swift`, `Sources/Renamer/AboutWindow.swift`,
  `Sources/Renamer/Resources/Localizable.xcstrings`
- Modify: `Sources/Renamer/RenamerApp.swift`
- Test: `Tests/RenamerTests/AppVersionTests.swift`, `Tests/RenamerTests/FileListModelTests.swift`

**Interfaces:**
- Consumes: `Scanner`, `ScanOptions`, `FileItem`, `ProtectedPaths`.
- Produces:
  - `enum AppVersion { static let current = "0.1.0" }` — test reads `VERSION` via `#filePath`
    (`../../VERSION`) and asserts equal (trimmed).
  - `@MainActor @Observable final class AppSettings` backed by `UserDefaults` (injectable suite):
    `scanOptions: ScanOptions` (stored as JSON under `scanOptions`), `extensionPolicy`,
    `protectedRules: [PathRule]` (default `ProtectedPaths.defaultRules()`), `func resetToDefaults()`.
  - `@MainActor @Observable final class FileListModel` with `items: [FileItem]` (deduplicated by
    `id`, order of arrival), `issues: [ScanIssue]`, `state: State` (`.idle`, `.scanning(ScanProgress)`,
    `.finished(ScanProgress)`), `var totalSize: Int64`, `func add(_ urls: [URL], options: ScanOptions)`
    (folders scanned, files loaded directly), `func cancel()`, `func remove(_ ids: Set<URL>)`,
    `func clear()`.
- [ ] **Step 1: Failing tests:** `AppVersionTests.testMatchesVersionFile`; `FileListModelTests`:
  adding a temp folder with 3 files reaches `.finished` with 3 items and `totalSize` = sum;
  adding the same folder twice keeps 3; `remove` drops one; `cancel()` during a 20 000-file scan
  returns to a non-scanning state.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: UI** (no unit tests; checked by running):
  - `RenamerApp`: `WindowGroup` → `MainWindow` (min 900×560), `Settings { SettingsView }`,
    `Window("About renamer", id: "about")` with `LGAboutView(appName: "renamer", version: AppVersion.current, …)`
    and an "About renamer" command replacing `.appInfo`.
  - `MainWindow`: `NavigationSplitView` sidebar with one item "Renamer" (`pencil.and.list.clipboard`
    or `character.cursor.ibeam`); detail `FileListView`; `.inspector` showing the selected file's
    details (path, size, dates, type, EXIF when an image, protected state) toggled by a toolbar button (⌘⌥I).
  - `FileListView`: toolbar "Add Files…" (⌘O, `NSOpenPanel` files + folders, multiple), "Clear";
    drop target for file URLs (`.dropDestination(for: URL.self)`); `Table` with columns Name,
    Extension, Size, Created, Modified, Status (`LGChip`: "Protected" bad, "Not on this Mac"
    neutral for placeholders, "Read-only" warn), sortable via `KeyPathComparator`; delete key
    removes rows from the list (not from disk); empty state `LGStateView(.empty, title: "No files yet", message: "Drop files or folders here, or choose Add Files…", actionTitle: "Add Files…")`.
  - `StatusBar` (bottom, `safeAreaInset(edge: .bottom)`): "N files · size" (ByteCountFormatter),
    scanning progress (`ProgressView` + found count + current path, Cancel button), issues count
    as a button that opens a popover listing them.
  - `SettingsView` (`TabView`): **Scanning** — Include hidden files, Look inside packages, Follow
    symbolic links, Scan subfolders, Extension handling picker; **Safety** — protected folders list
    (path, Allow/Protect picker, add via `NSOpenPanel`, remove), `LGSettingsResetRow`. Use
    `LGSettingsSection`/`LGSettingsRow`.
  - Strings go into `Localizable.xcstrings` (SwiftUI `Text("…")` literals are extracted at build;
    add the catalog file with `"sourceLanguage": "en"`).
- [ ] **Step 6:** `swift build`, `swift test`, `swiftlint --strict` (if installed) clean; run
  `swift run`, add a folder, check table, sort, inspector, cancel, Settings, About, light + dark.
- [ ] **Step 7:** commit `Add the main window, file list, settings and About`.

### Task 7: App bundle script, docs

**Files:** Create `scripts/build-app.sh`, `Resources/Info.plist.template`; Modify `.gitignore`
(add `dist/`), `README.md`, `CHANGELOG.md`, `CLAUDE.md`, `.github/workflows/ci.yml` (add a
`bash scripts/build-app.sh` step).

- [ ] **Step 1:** script: `set -euo pipefail`; `swift build -c release --arch arm64 --arch x86_64`;
  assemble `dist/renamer.app/Contents/{MacOS/renamer,Info.plist,Resources/}` (copy the SwiftPM
  resource bundle `Renamer_Renamer.bundle` into `Contents/Resources`); Info.plist from the template
  with `CFBundleShortVersionString` and `CFBundleVersion` = `VERSION`, `CFBundleIdentifier`
  `io.github.jozeta.renamer`, `LSMinimumSystemVersion` 14.0, `NSHighResolutionCapable`;
  `codesign --force --sign - --options runtime dist/renamer.app`.
- [ ] **Step 2:** verify: `bash scripts/build-app.sh && lipo -archs dist/renamer.app/Contents/MacOS/renamer`
  → `x86_64 arm64`; `codesign --verify dist/renamer.app` → no output; `open dist/renamer.app` shows
  the window.
- [ ] **Step 3:** README (Installation with the script, Configuration listing every Phase 1
  setting with default, How to add and inspect files, roadmap Phase 1 = done), CHANGELOG
  Unreleased entries, CLAUDE.md commands. Run `bash ~/Desktop/code/tools/check-all.sh --repo .`.
- [ ] **Step 4:** commit `Add the app bundle script and document phase 1`.
