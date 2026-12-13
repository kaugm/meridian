# ADR 0003: Tree-sitter for structure; dedicated parsers for validation

**Status:** Accepted (2026-12-12)

## Decision

- **Tree-sitter** through **SwiftTreeSitter** (ChimeHQ), plus grammar
  packages for yaml, json, hcl, markdown, bash, dockerfile and toml. It
  handles highlighting, fold ranges, breadcrumbs and outline/structural
  navigation, in both the editor and the diff view, with incremental parsing
  on each edit.
- **YAML validation**: **Yams** (libyaml) for exact line/column errors,
  multi-document streams (Kubernetes) and duplicate keys.
- **JSON**: our **own strict parser** (~400 lines). It gives exact error
  positions, preserves key order and number literals, and builds a **lazy
  DOM** used by the JSON inspector and the tofu state and plan views.
  Foundation's `JSONSerialization` reorders keys and rewrites numbers, which
  is unacceptable for formatting state files and manifests.
- **Formatting never round-trips through a data model.** JSON format and
  minify are token-stream rewrites. YAML re-indent is CST-guided, keeps
  comments and anchors, and is offered only when the document parses.
- **Markdown preview**: cmark-gfm rendered into a `WKWebView` with page
  scripts off, ported from vtx's `MarkdownPane`.

## Highlighting (Phase 04)

- **Our own highlight queries** (`MeridianSyntax/HighlightQueries.swift`),
  not the grammars' bundled `highlights.scm`. The bundled files target
  different capture vocabularies (nvim-treesitter, Helix), and some grammar
  packages don't ship them as SwiftPM resources. Ours map every capture to
  one of 14 `SyntaxRole`s and are compiled and checked by the tests.
- *(Superseded by [ADR 0008](0008-theme-and-file-icons.md) and then
  [ADR 0009](0009-ayu-theme-and-folder-icons.md): the editor now uses
  ayu's light and dark token colours.)*
  **Colours come from the terminal's ANSI palette**, not built-in themes:
  keywords magenta, strings green, numbers and constants cyan, keys and
  headings blue, types red, functions and labels yellow, comments bright
  black. The editor then reads like the terminal beside it. Each colour is
  dynamic: for the current appearance it keeps its hue and darkens or
  lightens until it has 4.5:1 contrast with the editor background, so
  light and dark both work with any palette. This replaces the "built-in
  light and dark themes" in the Phase 04 plan.
- **Rendering attributes**, not text-storage attributes: TextKit 2 asks for
  colours per laid-out line, so only visible lines are ever coloured,
  and colouring never touches undo or the dirty state.
- **Parsing**: up to 256 KB synchronously on open; larger files parse in
  the background and stay plain until the tree arrives. Edits reparse
  incrementally on the main actor (measured ~4 ms per keystroke in a 5 MB
  YAML), which keeps the tree and the text always in step.
- Markdown uses the block grammar only (headings, fences, lists, quotes);
  the inline grammar (emphasis, code spans, links in text) isn't injected
  yet.

## Consequences

C grammars add 1–3 MB to the app. Grammars load lazily, so launch time is
unaffected.
