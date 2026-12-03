# Performance

Measured with `RENAMER_PERF=1 swift test -c release --filter PerformanceTests` on 100,000 generated
files (1,000 folders; series, numbered copies, Swedish names half stored decomposed; sizes
0–2 KiB with 1 % at 64 KiB, which keeps the test folder at about 170 MB; 2 % exact copies). The
benchmark fails when a budget is missed.

| Step | Budget | Before | After |
|---|---|---|---|
| Scan with metadata | 15 s | 14.9 s | 9.4 s |
| Preview, 5 steps | — | 2.6 s | 0.8 s |
| Validation | — | 8.4 s | 1.9 s |
| Preview + validation | 3 s | 11.0 s | 2.7 s |
| Duplicate scan (exact + names) | 60 s | 78 s | 18 s |
| Peak memory after the scan | — | 2,182 MB | 155 MB |
| Peak memory, whole run | 1,500 MB | 11.8 GB | 0.9 GB |

What was slow (found with `sample` on the test process):

- **Validation** standardized each proposal's folder URL several times per pass, and resolved
  symlinks (`realpath`) twice per proposal. Now each folder is standardized and resolved once
  (`ProtectedPaths.resolvedFolder(of:)` and `protection(forName:inResolvedFolder:)`), and the folder
  key is a native Swift string (bridged `NSString` keys hash through Unicode normalization).
- **Preview** compiled each regex step again for every file. Now `RegexStep.Prepared` compiles it
  once per run.
- **Duplicate scan** worked out the copy stem (several regular expressions) for both files of every
  candidate pair. Now each file's stem is worked out once (`MatchScorer.Stems`).
- **Scan** standardized each listed URL, which threw away the values the folder listing had
  prefetched, so every file's metadata was fetched twice, plus an `lstat` and a lookup of the parent
  folder's name. Listed children now read the prefetched values (`FileItem.load(listed:in:parentName:)`)
  and keep the same standardized URL as `FileItem.load(_:)`.
- **App main thread**: the file table filtered and sorted all rows in `body`, on the main thread,
  for every scan batch and every preview update; with 100,000 files the window stopped responding.
  `VisibleRows` now does it off the main thread, one sort at a time, merging the requests that
  arrive meanwhile. The rename preview had the same pile-up (nine computations at once during a
  scan, because cancelling a task doesn't stop its detached work); now a new preview waits for the
  one in flight and runs only if it is still the newest.
- **Memory**: the scan and the duplicate scan run on threads without a run loop, so Foundation's
  temporary objects were never freed until the work ended. An autorelease pool per folder, per
  hashed file, per blocking key and per scored pair frees them as the work goes.

## In the app

Checked with the same 100,000 files in a folder on the Desktop (deleted afterwards), the 6-step
demo pipeline in place: every file listed and the preview complete about 15–20 s after opening;
the window answered accessibility queries in under 0.2 s throughout; Escape cancelled the scan at
once (CPU back to idle, the preview complete for the files found); scrolling 4,000 rows stayed
smooth.
