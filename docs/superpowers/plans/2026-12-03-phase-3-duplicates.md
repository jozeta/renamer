# Phase 3: Duplicate Finder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Find identical files (hash) and likely related files (name and metadata), group them with
explained 0–100 scores, and show the groups with a comparison view. Nothing is deleted in this
phase (selection, Trash and delete are phase 4).

**Architecture:** FileCore gains streaming hashing and a SQLite hash cache (system `SQLite3`, no
third-party code). A new `DuplicateEngine` target (no UI imports) runs collect → exact →
similar → score → group as a cancellable async pipeline with progress. The app gets a Duplicates
section (setup, progress, results outline, comparison) and Settings → Duplicates.

**Tech Stack:** Swift 6, CryptoKit (SHA-256; `Insecure.SHA1`/`MD5` labelled "compatibility"),
SQLite3 (system library), QuickLookThumbnailing, SwiftUI `OutlineGroup`/`List`, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-03-renamer-design.md` (§6.1 HashCache, §6.3, §6.5
Duplicates, §7, §9, §10 decisions 3 and 4).

## Global Constraints

- Only identical full hashes score 100; every heuristic score is capped at 99 and carries its evidence.
- Never call a score a probability; UI text says "score".
- Cloud placeholders (`isCloudPlaceholder`) are never read: no hashing, no thumbnails; name and metadata only.
- Hard links (same volume + file ID) are one file, never duplicates of each other.
- Zero-byte files form their own group, "Empty files", never mixed with other identical groups.
- Hashing runs off the main actor, at most `concurrency` reads at a time (default 4), cancellable, with progress.
- Engines never import SwiftUI/AppKit; tests never touch user data (temporary directories only).
- No placeholder controls: no Trash/Delete/selection buttons in this phase.
- Categories: 100 exact, 90–99 very high, 75–89 high, 50–74 possible, < 50 hidden by default.

## Review Focus

1. Two files with the same size but different content (differing only in the middle, beyond both
   64 KiB partial-hash windows) must not group as identical — Task 2.
2. A file changed after it was cached (same path, new modification date or size) must be hashed
   again, not served from the cache — Task 1.
3. Hard links and a file listed twice (two roots overlapping) must not form a duplicate group — Task 3.
4. A huge name block (thousands of `IMG_0001.jpg`-like names) must be capped with a warning, not
   compared pairwise without limit — Task 4.
5. Cancelling mid-scan stops reading files promptly and leaves no partial groups shown as final — Tasks 6 and 7.

---

### Task 1: Hashing and the hash cache (FileCore)

**Files:** Create `Sources/FileCore/FileHasher.swift`, `Sources/FileCore/HashCache.swift`;
Modify `Package.swift` (link `sqlite3` for FileCore: not needed: `import SQLite3` links the system library);
Test `Tests/FileCoreTests/FileHasherTests.swift`, `Tests/FileCoreTests/HashCacheTests.swift`

**Interfaces:**
- Produces: `public enum HashAlgorithm: String, Codable, Sendable, CaseIterable { case sha256, sha1, md5 }`;
  `public enum FileHasher { static func partial(_ url: URL, algorithm:) throws -> String` (first +
  last 64 KiB; whole file when ≤ 128 KiB) `; static func full(_ url: URL, algorithm:, isCancelled: () -> Bool) throws -> String }`
  (1 MiB chunks, lowercase hex); `public final class HashCache: @unchecked Sendable` with
  `init(url: URL) throws`, `lookup(_ item: FileItem, algorithm:) -> CachedHashes?`,
  `store(_ item: FileItem, algorithm:, partial: String?, full: String?)`, `removeMissing() -> Int` (entries whose file is gone; not `prune(keeping:)`, which would drop the cache of folders outside this scan), `count`;
  `public struct CachedHashes: Sendable, Equatable { partial: String?; full: String? }`.
  Key = volume ID + file ID + path; valid only while size and modification date match.
- [ ] **Step 1: Failing tests:** SHA-256 of "abc" = `ba7816bf…15ad` and of an empty file =
  `e3b0c442…b855`; MD5/SHA-1 known vectors; partial hash equal for two 1 MiB files differing only
  at offset 512 KiB, full hash different; cancellation stops `full` with `CancellationError`;
  cache round-trip; changing the file's size or modification date invalidates the entry; a corrupt
  cache file is replaced by a new empty one (never crashes).
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Add file hashing and the hash cache`.

### Task 2: Exact duplicates (DuplicateEngine)

**Files:** Modify `Package.swift` (target `DuplicateEngine` depends on FileCore; test target);
Create `Sources/DuplicateEngine/ExactMatcher.swift`, `Sources/DuplicateEngine/DuplicateModels.swift`;
Test `Tests/DuplicateEngineTests/ExactMatcherTests.swift`

**Interfaces:**
- Produces: `public struct DuplicateGroup: Identifiable, Sendable { id: UUID; kind: MatchKind; files: [FileItem]; score: Int; evidence: [Evidence]; pairs: [PairScore] }`;
  `public enum MatchKind: String, Sendable { case identical, emptyFiles, likelyRelated, visuallySimilar }`;
  `public struct Evidence: Sendable, Equatable { criterion: String; observed: String; contribution: Int }`;
  `public struct ExactMatcher { init(algorithm:, cache: HashCache?, concurrency: Int); func groups(_ items: [FileItem], progress: @Sendable (HashProgress) -> Void) async throws -> (groups: [DuplicateGroup], hashes: [URL: String], issues: [ScanIssue]) }`.
- [ ] **Step 1: Failing tests:** three copies of a file → one identical group of 3, score 100;
  same size different content → no group (Review Focus 1); zero-byte files → `.emptyFiles` group;
  placeholders skipped and reported; unreadable file → `ScanIssue`, rest still grouped; cached
  full hash used without reading (count reads with an injected reader); concurrency limit
  respected (max simultaneous reads ≤ limit, measured with an injected reader).
- [ ] **Step 2–4:** fail, implement, pass. **Step 5:** commit `Find exact duplicates by size and hash`.

### Task 3: Collect and normalize (DuplicateEngine)

**Files:** Create `Sources/DuplicateEngine/Collector.swift`; Test `Tests/DuplicateEngineTests/CollectorTests.swift`

**Interfaces:**
- Produces: `public enum Collector { static func unique(_ items: [FileItem]) -> [FileItem] }` (drops
  folders, packages kept as single items only when `isPackage`, collapses same path and same
  volume+fileID; keeps the first); `public enum NameNormalizer { static func stem(_ name: String) -> String }`
  (lowercase, diacritics removed, separators `_ - .` → space, collapsed, suffixes ` (1)`, ` copy`,
  ` copy 2`, `_001`, `-1` stripped).
- [ ] **Step 1: Failing tests:** hard link pair → one item (Review Focus 3); same URL twice → one;
  `"Résumé (1).PDF"` → `"resume"`; `"IMG_0001 copy 2.jpg"` → `"img 0001"`; `"report-final_v2"` stays `"report final v2"`.
- [ ] **Step 2–4; Step 5:** commit `Collect unique files and normalize names`.

### Task 4: Similarity with blocking (DuplicateEngine)

**Files:** Create `Sources/DuplicateEngine/Similarity.swift`, `Sources/DuplicateEngine/Blocking.swift`;
Test `Tests/DuplicateEngineTests/SimilarityTests.swift`, `Tests/DuplicateEngineTests/BlockingTests.swift`

**Interfaces:**
- Produces: `public enum Similarity { static func levenshtein(_:_:) -> Double` (normalized 0…1)
  `; static func jaroWinkler(_:_:) -> Double; static func tokenJaccard(_:_:) -> Double }`;
  `public struct Blocking { init(maxBlockSize: Int = 500, window: Int = 50); func candidatePairs(_ items: [FileItem]) -> (pairs: [CandidatePair], warnings: [String]) }`
  (blocks: same normalized stem; shared first word ≥ 3 chars; pairs deduplicated. No size-bucket block:
  identical content is found by hashing, and size + type alone scores below 50. A block over
  `maxBlockSize` is compared only between `window` neighbours in name order, with a warning.)
- [ ] **Step 1: Failing tests:** Levenshtein("kitten","sitting") = 1 − 3/7; Jaro-Winkler("MARTHA","MARHTA") ≈ 0.961;
  Jaccard of `"holiday photo"` vs `"photo holiday 2"` = 2/3; blocking finds `"report.pdf"`/`"Report (1).pdf"`;
  never pairs an item with itself; a block of 2 000 names yields a warning and ≤ 500·499/2 pairs from it (Review Focus 4).
- [ ] **Step 2–4; Step 5:** commit `Add name similarity with blocking`.

### Task 5: Scoring and grouping (DuplicateEngine)

**Files:** Create `Sources/DuplicateEngine/MatchScorer.swift`, `Sources/DuplicateEngine/ScoringConfiguration.swift`,
`Sources/DuplicateEngine/Grouping.swift`; Test `Tests/DuplicateEngineTests/MatchScorerTests.swift`, `GroupingTests.swift`

**Interfaces:**
- Produces: `public struct ScoringConfiguration: Codable, Sendable, Equatable` (weights: `sameName 60`,
  `similarName 50`, `sameSize 35`, `similarSize 10`, `sameType 5`, `sameDates 10`, `sameImageSize 10`,
  `sameCapture 20`; `minimumScore 50`; `dateTolerance 2 s`; `nameThreshold 0.85`); `public struct MatchScorer { init(_ config:); func score(_ a: FileItem, _ b: FileItem, metadata: (URL) -> ImageMetadata?) -> PairScore? }`
  (`PairScore { a: URL; b: URL; score: Int; evidence: [Evidence] }`, total = min(99, sum)); `public enum ScoreCategory { static func of(_ score: Int) -> String }`;
  `public enum Grouping { static func likelyRelated(_ pairs: [PairScore], items: [URL: FileItem], excluding identical: Set<URL>) -> [DuplicateGroup] }`
  (union-find; group score = lowest pairwise score; kind `.likelyRelated`).
- [ ] **Step 1: Failing tests:** same normalized name + same size → ≥ 90 and ≤ 99 with evidence
  naming both; similar name only → 50–74; different everything → nil; heuristic never 100 even when
  every weight applies; explanation strings contain observed values (e.g. "4032×3024"); A–B 90,
  B–C 60 → one group of 3 with score 60; pairs inside one identical group are left out (a file with an exact copy can still be related to a third file); names differing only in digits (IMG_0001 / IMG_0002, Chapter 1 / 2) get no name points.
- [ ] **Step 2–4; Step 5:** commit `Score matches with evidence and group them`.

### Task 6: The scan pipeline (DuplicateEngine)

**Files:** Create `Sources/DuplicateEngine/DuplicateScan.swift`; Test `Tests/DuplicateEngineTests/DuplicateScanTests.swift`

**Interfaces:**
- Produces: `public struct DuplicateScanOptions: Codable, Sendable, Equatable { algorithm; findExact = true; findSimilarNames = true; minimumSize: Int64 = 1; includeEmptyFiles = true (minimumSize would otherwise drop the empty files their group needs); concurrency = 4; scoring: ScoringConfiguration }`;
  `public enum DuplicateScanEvent: Sendable { case stage(String), progress(HashProgress), issue(ScanIssue), finished(DuplicateResult) }`;
  `public struct DuplicateResult: Sendable { groups: [DuplicateGroup]; issues: [ScanIssue]; warnings: [String]; filesCompared: Int; potentialSaving: Int64 }`;
  `public struct DuplicateScan { init(options:, cache: HashCache?); func run(_ items: [FileItem]) -> AsyncStream<DuplicateScanEvent> }`
  (detached task; `onTermination` cancels; groups sorted by kind, then score, then saving).
  `potentialSaving` = per group, sum of sizes minus the largest (labelled "up to").
- [ ] **Step 1: Failing tests:** a fixture folder (3 identical, 2 related names, 1 unique, 1 empty
  pair) gives 1 identical + 1 empty + 1 related group with the right saving; cancelling after the
  first `.stage` ends the stream without `.finished` (Review Focus 5); `findSimilarNames = false` gives no related groups.
- [ ] **Step 2–4; Step 5:** commit `Run duplicate scans as a cancellable pipeline`.

### Task 7: Duplicates UI

**Files:** Create `Sources/Renamer/Duplicates/DuplicatesModel.swift`, `DuplicatesView.swift`,
`DuplicateGroupRow.swift`, `ComparisonView.swift`, `Thumbnail.swift`; Modify `MainWindow.swift`
(section `.duplicates`, ⌘1–3), `AppSettings.swift` + `SettingsView.swift` (Duplicates tab:
algorithm, minimum size, concurrency, similar names on/off, minimum score, weights with reset);
Test `Tests/RenamerTests/DuplicatesModelTests.swift`

**Interfaces:**
- Consumes: `DuplicateScan`, `HashCache(url: …/renamer/hash-cache.sqlite)`, `FileListModel.items` or own folder list.
- Produces: `@MainActor @Observable final class DuplicatesModel` — `folders: [URL]`, `state`
  (`idle / scanning(stage, progress) / finished(DuplicateResult) / failed(String)`), `start()`, `cancel()`,
  `filter` (all / identical / related), `minimumScore`.
- [ ] **Step 1: Failing tests:** model with a temp folder finishes with the expected groups;
  cancel returns to idle with no result; minimum score filter hides lower groups.
- [ ] **Step 2–4:** fail, implement, pass.
- [ ] **Step 5: UI:** setup (folder list with add/remove, "Use the files in the Renamer list",
  Find Duplicates button), progress (`LGStateView(.loading)` with stage, files hashed of total,
  rate, Cancel), results: groups as rows (score chip: "100 Identical content" ok, 90–99 warn …,
  file count, total size, "up to N saved", explanation), expand to file rows (thumbnail for local
  images via QuickLookThumbnailing, never for placeholders; name, folder, size, modified, hash
  prefix); comparison view (inspector) for the selected group: every pair with its evidence table.
  Show in Finder in a context menu. Empty result: `LGStateView(.success, "No duplicates found")`.
- [ ] **Step 6:** build, all tests, lint; run the app on a demo folder; screenshots light + dark.
- [ ] **Step 7:** commit `Add the Duplicates section`.

### Task 8: Docs

- [ ] README (Duplicates how-to, scores and categories explained, Settings → Duplicates table,
  screenshots), CHANGELOG Unreleased, CLAUDE.md layout. Standards check. Commit `Document the duplicate finder`.
