# ADR 0026: YAML and JSON tools

**Status:** Accepted (2026-12-14). Phase 08. Builds on
[ADR 0003](0003-syntax-and-formats.md); adds to the status bar of
[ADR 0013](0013-status-bar-sync-and-blame-line.md) and the popups of
[ADR 0022](0022-status-bar-popups.md).

## Context

Phase 08 makes YAML and JSON first-class: validation, formatting, Go to
Key and a JSON inspector. The phase file asks for an editor toolbar strip,
a Format menu, and a Kubernetes document list in the breadcrumbs. The
window is deliberately flat and minimal (ADR 0006, ADR 0017): no feature
toolbars, no duplicate entry points, status in the status bar. And
Phase 04's breadcrumbs and folding were never built.

## Decision

- **Parsers in MeridianFormats**, which now depends on MeridianCore (for
  `Diagnostic`, shared with Phase 11's `tofu validate`) and Yams.
  - `JSONParser`: strict RFC 8259 over UTF-8 bytes, iterative (no stack
    overflow on deep nesting), first error with a plain message and an
    exact position, duplicate keys as warnings. Checked against
    JSONTestSuite's `y_` and `n_` cases.
  - `JSONDocument`: the lazy DOM. Parsing records only where each object
    and array starts and ends; children are found by scanning one level
    and jumping over nested containers, values decode on access. 50 MB
    parses in one pass (under 3 s in a debug test build).
  - `JSONFormatter`: pretty and minified output as token rewrites; the
    caret follows its token, since the n-th token stays the n-th.
  - `YAMLValidator`: Yams/libyaml, document by document, one syntax error
    (libyaml stops there) or every duplicate key of a mapping; columns
    converted from Unicode scalars to UTF-16; tab indentation gets its own
    message.
  - `YAMLReindent`: a line pass over the block structure (a stack of
    levels, sequence dashes, block scalars, flow and quoted continuations,
    comments placed with the line they describe). It changes only
    whitespace and **verifies itself**: the result must parse to equal
    documents and differ only in whitespace, or it is refused. Files with
    explicit indentation indicators (`|2`) are refused. Golden files in
    `Tests/MeridianFormatsTests/Golden`.
  - `OutlineEntry`/`OutlineSearch`: every key path with its value and
    position; fuzzy over paths, or `key:` / `value:` prefixes.
- **Live checks**: each YAML or JSON buffer is checked off the main actor
  when it loads and 300 ms after typing stops; a result for text that has
  changed since is dropped. Large files (8 MB+) are checked only on
  Format › Validate (ADR 0002).
- **Showing problems**: a red or yellow, bold line number in the gutter
  (the git bar keeps its column), a squiggle drawn with the text view's
  background (visible lines only), and `ProblemsStore`, whose counts in
  the status bar open the **Problems popup** (`StatusMenuPopup`, with a
  severity icon in the checkmark column), each row jumping to its place.
  Go › Next/Previous Problem (⌘' / ⇧⌘').
- **No editor toolbar strip.** The tools are in a **Format menu** (an
  editor menu like Edit, not a feature menu) and at the top of the
  editor's context menu for YAML and JSON files. Format Document is ⇧⌘I;
  for YAML it re-indents. Go to Key is ⇧⌘O in the Go menu.
- **Go to Key** is a borderless child panel over the top of the editor, in
  the status bar popups' look, which can be key so its field takes typing.
- **Kubernetes documents** are a status bar item, shown only for YAML with
  more than one document: the caret's document (`Deployment/api`), with a
  popup listing all to jump to. There is no breadcrumbs bar to hold it.
- **JSON inspector**: an `NSOutlineView` over the lazy DOM with a filter
  (off the main actor, newest wins, results listed flat and revealed in
  the outline on click), Copy Path, Copy Value, Show in Editor. JSON files
  from 8 MB open in it instead of the editor (Open as Text up to 128 MB);
  Format › Inspect JSON shows it for any JSON tab.
- **Fold All / Unfold All** stay disabled placeholders: folding belongs to
  Phase 04's unfinished folding spike (ADR 0002).

## Consequences

- One error per YAML file at a time, as libyaml gives; fixing it reveals
  the next.
- Re-indent may refuse unusual files (document-marker content, `|2`), and
  says why; it never produces YAML that means something else.
- Problems cover open files only, as in VS Code; closing a tab drops them.
