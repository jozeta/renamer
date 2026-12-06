# More rename steps, case styles, a search progress bar and a file-type filter

Date: 2026-12-06. Follows the user's feedback after trying the app on the sample files.

## Why

The Renamer had dates, paths and file details only as template tokens, which users don't find;
it had no random values, GUIDs, number padding, character-kind removal, extension change or
truncation, and five case styles. The duplicate search showed a progress bar only while hashing
(a spinner the rest of the time, so long searches looked stuck), and couldn't be narrowed to one
kind of file.

## Goals

1. **Insert steps** (one step kind, `insertValue`, with a value and a position: start, end, an
   index, before or after text, like Insert):
   - **Date**: created, modified, EXIF date taken, or now; a format (presets plus custom, checked
     like Settings' date format). A file without that date is left as it is, with a warning.
   - **Folder**: the names of the last 1–5 folders above the file, joined by a separator.
   - **Random**: N digits, letters or letters-and-digits (1–32).
   - **GUID**: full (36 characters) or short (8), lower or upper case.
   - **File info**: size ("3.2 MB"), image size ("4032x3024"), camera model, or the file's kind
     (its extension's category: Image, Video, Audio, Document, Archive, Other).
2. **Pad Numbers**: every run of digits padded with zeros to a width (1–10): "track 1" → "track 01".
3. **Remove by Kind**: remove digits, punctuation, symbols, emoji or whitespace; or keep only
   letters, digits and spaces.
4. **Change Extension** (set a new one, empty removes it; works on the extension whatever the
   step's target) and **Truncate** (to N characters, 1–255, of the step's target).
5. **Case styles**: camelCase, PascalCase, snake_case, kebab-case, SCREAMING_SNAKE_CASE, Smart
   Title Case (small words lower except first and last, English and Swedish lists; all-caps words
   of 2+ letters kept), First Letter (upper-case only the first letter, the rest untouched), and
   rAnDoM case.
6. **One progress bar for the whole search**: stage "n of m" with its name, files done of total,
   data read, and time left once it can be estimated. Collecting files shows the count found.
7. **File-type filter**, both ways: in the search setup, only search the chosen kinds (Images,
   Videos, Audio, Documents, Archives, Other) and/or extensions (jpg, png); on the results, show
   only groups with a file of the chosen kinds, without a new search.

## Non-goals

No new template tokens beyond what the steps need, no network, no undo changes (steps only make
names; renames already go through the journal), no file-content-based type detection (the kind
comes from the extension / content type FileCore already reads).

## Anti-goals

- A random value that changes between preview and rename: the app renames exactly the confirmed
  plan; random values also stay the same while the user edits other steps (a seed kept per
  session, mixed with the file's path and the step id). A "New Random Values" button re-rolls.
- Silent collisions: random or truncated names that clash are reported like every collision.
- Presets that crash or run forever: new options are range-checked by `PresetCodec.problem(with:)`
  with the same limits the editor uses (`StepLimits`).

## Approaches

- **New steps as template presets** (each menu entry adds an Insert step with a token): least
  code, but options like "last 2 folders" or GUIDs need new tokens anyway and the editor would show
  raw `{tokens}`. Rejected: the point is that users don't find tokens.
- **One structured `insertValue` step** with a value enum, plus small dedicated steps for pad,
  remove-by-kind, extension and truncate (chosen): each gets a proper editor, presets stay
  readable JSON, and the engine renders values in one place.
- **A separate step kind per value**: same behaviour as the chosen one with five times the
  switch cases. Rejected.

Progress: drive one bar from the stages the engine already reports, with stage weights, rather
than changing the engine's events (it already reports stage and per-stage counts).

Type filter: a `FileKind` classifier in DuplicateEngine (content type first, extension second),
used by the scan options (before) and by `DuplicatesModel` (after, a display filter like the
minimum score).

## Left to the builder

Exact labels, the format presets offered, stage weights, icons.
