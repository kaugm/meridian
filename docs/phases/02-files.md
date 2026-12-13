# Phase 02: Files sidebar and preview

**Goal:** fast, lazy project file navigation with filter, favorites and a
read-only preview.

**Depends on:** 01

## Scope

**In:** `FilesStore`, lazy tree, FSEvents, ignore handling, hidden toggle,
filter, favorites, file context menus, plain-text preview tab, a
performance benchmark and the SwiftUI-vs-NSOutlineView decision.

**Out:** highlighting (04), git badges (06), editing (03).

## Tasks

- [x] `FilesStore`: directory nodes load on expand, sorted (folders first,
      natural sort), cancellable loads.
- [x] Ignore handling: in a git repo use `git ls-files -co
      --exclude-standard --directory` per expanded folder (or once, cached);
      outside a repo, built-in excludes (`.git`, `.terraform`,
      `node_modules`) plus `.meridian.toml` `[files] exclude`. "Show
      ignored" and "Show hidden" toggles (View menu + sidebar footer).
      *Later (ADR 0006): dotfiles always show, the footer is gone and the
      filter field moved to the title bar.*
- [x] FSEvents stream per project (`MeridianCore`), debounced at 150 ms;
      updates only the affected loaded nodes and keeps selection and
      expansion.
- [x] Filter field (Cmd-Option-F focus; moved to Cmd-Shift-O in Phase 03,
      which needs Cmd-Option-F for Find and Replace): fuzzy match on names across the
      loaded and indexed tree; matches highlighted; Esc clears.
- [x] Favorites section above the tree: add/remove from context menu,
      reorder by drag, persisted in `ProjectState`.
- [x] Context menu: Open, Open in Preview, Reveal in Finder, Copy Path,
      Copy Relative Path, Open in Terminal Here (enabled in 05), New
      File/Folder, Rename, Move to Trash (confirm). Undo for rename/new.
- [x] Preview: single-click opens a *preview tab* (read-only text view
      for now, first 1 MB with "Open full file"); binary and large-file
      detection.
- [x] Keyboard: arrows, Return opens, Cmd-Down opens, Cmd-Up selects
      parent, Space shows Quick Look.
- [x] Benchmark: a generated fixture with 10k files in one directory and
      a deep tree. Record expansion and scroll results in
      `docs/decisions/0005-file-tree-view.md`, and switch to
      `NSOutlineView` if under target.

## Acceptance criteria

- [x] Opening a 10k+ file repo shows the tree immediately, and expanding
      the largest folder is within budget (ARCHITECTURE §5).
- [x] Creating, renaming and deleting files in a terminal updates the tree
      within ~200 ms without losing expansion.
- [ ] Filter, favorites, hidden/ignored toggles and the context menu work
      with mouse and keyboard.
- [x] ADR 0005 records the tree view decision with numbers.

## Kickoff prompt

```
We're starting Phase 02 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md,
docs/ARCHITECTURE.md (§3 file watching, §4 Files, §5) and
docs/phases/02-files.md. Port FileWatcher from
~/dev/vtx_terminal/Sources/VTX/MarkdownPane.swift into MeridianCore. Propose
a short plan, then implement, including the 10k-file benchmark and ADR 0005.
Tick boxes in the phase file, keep the build warning-free, and give me a
manual test checklist. Don't commit until I ask.
```
