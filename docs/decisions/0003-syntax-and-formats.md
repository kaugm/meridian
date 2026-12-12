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

## Consequences

C grammars add 1–3 MB to the app. Grammars load lazily, so launch time is
unaffected.
