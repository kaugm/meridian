# Phase 04: Syntax, folding, Markdown

**Goal:** tree-sitter-powered highlighting, folding and breadcrumbs in the
editor and previews, plus a rendered Markdown preview.

**Depends on:** 03

## Scope

**In:** `MeridianSyntax` (SwiftTreeSitter, language registry with yaml,
json, hcl, markdown, bash, dockerfile and toml), incremental parse on
edit, visible-range highlighting, light/dark themes, folding (spike
first), breadcrumbs, the outline used later by "Go to key", and the
Markdown preview ported from vtx.

**Out:** validation/format (08).

## Tasks

- [ ] **Folding spike first** (half a day at most): TextKit 2
      layout-fragment hiding vs placeholder-attachment fallback. Record
      the result in ADR 0002.
- [x] Language registry: detect by extension, filename (`Dockerfile`,
      `.terraform.lock.hcl`), and shebang; grammars loaded lazily.
- [x] Incremental parsing: apply `NSTextStorage` edits as tree-sitter
      `InputEdit`s, then reparse off the main actor and apply the result
      only if the text version still matches. *Done differently: the
      first parse of a file over 256 KB runs off the main actor (version
      checked); edits reparse incrementally on it, ~4 ms per keystroke in
      a 5 MB YAML (ADR 0003).*
- [x] Highlighting: `highlights.scm` captures mapped to theme roles,
      rendering attributes on the visible range plus a margin, refreshed
      on scroll and edit. Built-in light and dark themes follow system
      appearance. *Done with our own queries and the terminal's ANSI
      palette, contrast-adjusted for light and dark (ADR 0003); since
      replaced by GitHub's Primer palettes (ADR 0008), then by ayu's
      (ADR 0009). Markdown
      inline highlighting (emphasis, code spans) is still to do.*
- [ ] Folding: fold ranges from queries (YAML mappings/sequences, JSON
      objects/arrays, HCL blocks, Markdown sections), gutter chevrons,
      Fold/Unfold/Fold All/Unfold All (Format menu, Cmd-Option-[ / ]).
- [ ] Breadcrumbs bar above the editor from the syntax tree (YAML key path
      with sequence indices, JSON path, HCL `resource "x" "y"` › block); a
      click on a crumb lists its siblings in a menu.
- [ ] Outline API (`[OutlineItem(path, range)]`) for 08 and 10.
- [ ] YAML: indentation guides drawn in the text view background.
- [ ] Markdown: port vtx `MarkdownPane` rendering (cmark-gfm with tables,
      task lists, strikethrough, autolinks and footnotes; front matter as a
      table; page scripts off; theme CSS) into a `WKWebView` representable.
      Toggle rendered/source (Cmd-Shift-V), live update on edit (debounced),
      and keep the scroll position.
- [x] Previews from 02 now use highlighting.

## Acceptance criteria

- [ ] YAML, JSON, HCL, Markdown, shell and Dockerfile highlight correctly
      in light and dark.
- [x] Typing in a 5 MB YAML keeps highlighting correct with no visible lag.
      *(~4 ms per keystroke, release build; edits match a fresh parse in
      the tests.)*
- [ ] Folding works by gutter click and menu; breadcrumbs track the cursor.
- [ ] The Markdown preview matches vtx's rendering and updates while
      typing.

## Kickoff prompt

```
We're starting Phase 04 of Meridian. Read CLAUDE.md, docs/ARCHITECTURE.md
(§4 Editor), docs/decisions/0002-textkit2-editor.md,
docs/decisions/0003-syntax-and-formats.md and docs/phases/04-syntax.md.
Start with the folding spike and report the result to me before building
the rest. Port the Markdown rendering from
~/dev/vtx_terminal/Sources/VTX/MarkdownPane.swift. Tick boxes in the phase
file, keep the build warning-free, and give me a manual test checklist.
Don't commit until I ask.
```
