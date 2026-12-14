# ADR 0005: The file tree is an NSTableView of flat rows

**Status:** Accepted (2026-12-12)

## Context

ARCHITECTURE §4 started the Files sidebar on a SwiftUI `List` and said to
switch to AppKit if the Phase 02 benchmark missed the budget in §5:
expanding a 10k-entry folder shows its first rows in under 100 ms, and
scrolling holds 60 fps.

The tree model (`MeridianCore.FileTree`) produces a flat array of
`FileRow`s (indentation by depth) rather than a nested outline, so any list
view can show it.

## Benchmark

`Meridian --benchmark-file-tree <out.json>` (see `Debug/FileTreeBenchmark`)
builds a fixture with 10,000 files in one folder and a 20-level deep tree,
times the core steps, then drives a real project window: it expands the
big folder and measures the time until the first child row is created,
scrolls through all rows by 120 pt per display frame for 6 s while
recording frame intervals, then creates, renames and deletes a file on
disk and times each until the rows reflect it.

Release build, macOS 26.6, 60 Hz display. Medians of 7 runs for core steps;
three runs for the UI.

| Core step (10k entries) | ms |
|---|---|
| `readdir` listing + natural sort (`DirectoryReader`) | 12.8 |
| `FileManager.contentsOfDirectory` + resource values, no sort | 29.5 |
| Natural sort alone (`NaturalOrder`, UTF-8) | 13.0 |
| Sort with `localizedStandardCompare` | 49.7 |
| Flatten tree to rows (10,004 rows) | 9.8 |
| Fuzzy filter over 11,002 indexed names | 38.6 |

| View | Expand → first row | Collapse | Scroll |
|---|---|---|---|
| SwiftUI `List` with Favorites section | 374–397 ms | 37–40 ms | 60 fps, 0–1 long frames |
| SwiftUI `List`, flat, data-driven | 235–245 ms | 34–38 ms | 60 fps, 0 long frames |
| **`NSTableView`, span updates** | **61–68 ms** | **8 ms** | **60 fps, 0–1 long frames** |

External changes with the `NSTableView` tree (FSEvents at 150 ms latency,
then a 10k-entry folder reload): create 48–214 ms, rename 139–154 ms,
delete 155–157 ms, with the folder still expanded.

## Decision

- The tree is an **`NSTableView`** (`FileTreeTable`, a representable) over
  `FilesStore.displayedRows`, not an `NSOutlineView`: the rows are already
  flat. Each update compares the new rows with the previous ones and
  applies the one changed span (common prefix and suffix kept) as a single
  `removeRows`/`insertRows`, so expanding a 10k folder inserts 10k rows
  without diffing them. Selection is by path.
- SwiftUI keeps everything around it: the filter field, the Favorites list
  (a few rows, reorderable with `onMove`), the footer toggles, alerts and
  confirmation dialogs.
- The context menu is built per click from a `[FileMenuItem]` list that the
  SwiftUI view supplies; keyboard handling (Return, Command-Up/Down,
  Left/Right, Space) is in the table subclass.
- Folders are listed with `readdir` (`d_type`, `stat` only for symlinks) and
  sorted with `NaturalOrder` on UTF-8 bytes. (ADR 0020 replaced `readdir`
  with `getattrlistbulk` to show file sizes, keeping `readdir` as a
  fallback.)

## Consequences

- SwiftUI's `List` was not slow to scroll; it was slow to *diff* 10k
  identities on every change. Other long lists (git history, tofu state)
  should start from the same flat-rows-plus-span-update pattern.
- Row cells are AppKit (`FileCellView`), so they don't share SwiftUI
  styling for free; git badges (Phase 06) go into the cell's badge stack.
- `NaturalOrder` compares non-ASCII characters by code point, not by
  locale. File names in infrastructure repos are overwhelmingly ASCII;
  revisit if that proves wrong.
- `FileManager` is used only where speed doesn't matter (file operations).
