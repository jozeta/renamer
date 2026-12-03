# Performance

Measured with `RENAMER_PERF=1 swift test -c release --filter PerformanceTests` on 100,000 generated
files (1,000 folders; series, numbered copies, Swedish names half stored decomposed; sizes
0–2 KiB with 1 % at 64 KiB, which keeps the test folder at about 170 MB; 2 % exact copies). The
benchmark fails when a budget is missed.

| Step | Budget | Before | After |
|---|---|---|---|
| Scan with metadata | 15 s | 14.9 s | 14.8 s (open, see below) |
| Preview, 5 steps | — | 2.6 s | 0.8 s |
| Validation | — | 8.4 s | 1.9 s |
| Preview + validation | 3 s | 11.0 s | 2.7 s |
| Duplicate scan (exact + names) | 60 s | 78 s | 18 s |
| Peak memory | — | 11.8 GB | 3.2 GB |

What was slow (found with `sample` on the test process):

- **Validation** standardized each proposal's folder URL several times per pass, and resolved
  symlinks (`realpath`) twice per proposal. Now each folder is standardized and resolved once
  (`ProtectedPaths.resolvedFolder(of:)` and `protection(forName:inResolvedFolder:)`), and the folder
  key is a native Swift string (bridged `NSString` keys hash through Unicode normalization).
- **Preview** compiled each regex step again for every file. Now `RegexStep.Prepared` compiles it
  once per run.
- **Duplicate scan** worked out the copy stem (several regular expressions) for both files of every
  candidate pair. Now each file's stem is worked out once (`MatchScorer.Stems`).

Still open:

- **Scan** is at its budget. `FileItem.load` standardizes the URL, which drops the values the folder
  listing prefetched, so every file's metadata is fetched again, plus an `lstat` and a lookup of the
  parent folder's name. Planned fix: a load for listed children that keeps the prefetched URL and
  takes the parent name from the scanner.
- **Memory** after the scan is about 2.2 GB for 100,000 files, more than the items need. Not
  investigated yet.
