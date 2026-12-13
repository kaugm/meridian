# Phase 03: Editor core

**Goal:** a reliable, native-feeling plain-text editor with tabs, saving,
and safety nets.

**Depends on:** 02

## Scope

**In:** `MeridianEditor` `CodeEditor` (NSTextView on TextKit 2) as a
representable, the line-number gutter, `EditorStore` with tabs, preview
tabs becoming permanent on edit, save/save as/revert, conflict detection,
recovery, go to line, find bar, comment toggle, auto-indent, indentation
settings.

**Out:** highlighting, folding and breadcrumbs (04); JSON/YAML tools (08).

## Tasks

- [x] `CodeEditor` representable: TextKit 2 explicitly (no fallback to
      TextKit 1; assert in debug), monospaced font from Settings, no smart
      quotes/dashes/substitutions, line wrapping toggle (View menu), a
      current-line highlight.
- [x] Gutter: a ruler view with line numbers that scales to large files
      (draw only visible fragments), and a marker API for later phases
      (diagnostics, git, folds).
- [x] `EditorStore`: tabs (open, close, reorder, Cmd-Shift-[ / ]), a
      dirty dot, a preview tab replaced by the next single-click and made
      permanent on edit or double-click, reopen closed tab (Cmd-Shift-T).
- [x] File I/O: encoding detection (UTF-8 default, BOM-aware), line ending
      preserved, atomic save, Save As, Revert, Save All.
- [x] On-disk changes through `FileWatcher`: clean buffers reload silently,
      while dirty buffers show a banner (*Keep mine / Reload / Compare*,
      with Compare disabled until 06).
- [x] Recovery: snapshot dirty buffers every 30 s to Application Support;
      offer restore on next open; clear on save or close-without-saving.
- [x] Close guards: tab, window and app quit with unsaved changes.
- [x] Editing commands: Go to Line (Cmd-L), native find/replace bar
      (`NSTextFinder`, Cmd-F / Cmd-Option-F), toggle comment (Cmd-/) by
      language comment token, indent/outdent (Cmd-] / Cmd-[),
      auto-indent on Return, tab width and spaces-vs-tabs (Settings,
      overridable per file by EditorConfig later if wanted).
- [x] Large-file mode at 8 MB, with a status note.
- [x] Status strip under the editor: line:col, selection length, encoding,
      line endings, indentation, language.

## Acceptance criteria

- [x] Editing a 5 MB file stays smooth; a 50 MB file opens in large-file
      mode.
- [ ] Undo/redo, find/replace, IME input and Services behave like TextEdit.
- [x] Killing the app with dirty buffers loses nothing on next launch.
- [x] External modification of an open file behaves as specified for clean
      and dirty buffers.

## Notes

- Filter Files moved from Cmd-Option-F to Cmd-Shift-O, so Cmd-Option-F can
  be Find and Replace as in every Mac editor. Close Tab is Cmd-W; Close
  Window moved to Cmd-Shift-W (replacing the save menu group had dropped
  SwiftUI's Close item).
- Recovery snapshots are taken 2 s after typing stops, and at least every
  30 s while typing goes on, so a kill loses at most a couple of seconds.
- `Meridian --benchmark-editor out.json` measures the acceptance numbers
  (ADR 0002, Phase 03 findings) and checks reload, conflict, close guard
  and recovery in a real window.

## Kickoff prompt

```
We're starting Phase 03 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md,
docs/ARCHITECTURE.md (§4 Editor), docs/decisions/0002-textkit2-editor.md
and docs/phases/03-editor-core.md. Propose a short plan, then implement.
Make sure NSTextView really uses TextKit 2 and never falls back. Tick boxes
in the phase file, keep the build warning-free, add tests for file I/O,
encoding and recovery, and give me a manual test checklist. Don't commit
until I ask.
```
