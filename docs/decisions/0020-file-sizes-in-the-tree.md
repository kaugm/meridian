# ADR 0020: File sizes in the tree, listed with getattrlistbulk

**Status:** Accepted (2026-12-13). Changes how folders are listed in
[ADR 0005](0005-file-tree-view.md).

## Context

The user asked for each file's size at the right of its tree row. The
tree listed folders with `readdir`, whose `d_type` tells files from
folders without a system call per entry (ADR 0005). A size needs more than
`readdir` returns. Folder counts were also considered and dropped: a
direct-child count that matches what expanding the folder shows needs a
listing of every child folder (hidden and ignored entries are filtered),
and a recursive count means walking whole subtrees such as `.terraform`.

## Benchmark

`Meridian --benchmark-file-tree`, release build, macOS 26, 10,000 files in
one folder, medians of 7 runs per launch, three launches:

| Listing only, no sort | ms |
|---|---|
| Bare `readdir`, no sizes (the old listing) | 4.2 |
| **`getattrlistbulk`** with name, type and size | **7.2–9.1** |
| `readdir` + `stat` per file (the fallback) | 22.3–24.0 |
| `FileManager` with resource values | 29.3–30.0 |

Listing with sizes plus the natural sort: 16.4–18.4 ms (12.8 ms before).
Expanding the folder to its first row: 73–76 ms, scrolling 60 fps with no
long frames. Those UI numbers were measured alongside other uncommitted
tree changes (sticky folder headers), so they are not a clean before and
after; the listing difference is 3–5 ms.

## Decision

- `DirectoryReader` lists with **`getattrlistbulk`**, asking for name,
  object type and file data length; one call returns a few hundred
  entries. Symlinks are `stat`ed as before, which also gives the size of
  the file a link points to. Where the volume doesn't support the call
  (`ENOTSUP`/`EINVAL` on the first call: some network and FUSE file
  systems) it falls back to `readdir` plus `stat`. A test checks that both
  paths list the same entries.
- `FileEntry.size` and `FileRow.size` carry the size; nil for folders,
  broken links and special files.
- `FileCellView` shows it at the right edge in dimmed 10 pt monospaced
  text, formatted like Finder (`0 bytes`, `4 kB`, `1.2 MB`, decimal units).
  The name truncates before the size does.
- Sizes stay current with no extra work: a file write is an FSEvents
  change to its folder, which the tree already lists again, and rows
  compare by value, so the changed row redraws.
- Search results (Files and Text) show no size: they come from
  `FileIndex`, not folder listings.

## Consequences

- `getattrlistbulk` can return more attributes at almost no cost
  (modification date, a folder's child count), so later row details start
  from here rather than from a `stat` per entry.
- The packed-buffer decoding is the riskiest code in the reader; it stays
  in `DirectoryReader` and is covered by tests against real folders.
- The size is what is on disk, not the contents of an edited, unsaved tab.
