# Phase 08: YAML and JSON tools

**Goal:** make YAML and JSON first-class: precise validation, safe
formatting, structural navigation, and a JSON inspector for huge
documents.

**Depends on:** 04 (can run before 06–07)

## Scope

**In:** `MeridianFormats` JSON parser/DOM/formatter, YAML validation (Yams)
and re-indent, the diagnostics pipeline into the editor (gutter, underline,
Problems popover), the Format menu and editor strip, Go to Key, search by
key/value, the JSON outline inspector, and Kubernetes multi-document
awareness.

**Out:** schema validation (Kubernetes OpenAPI, JSON Schema). That's a
candidate for later.

## Tasks

- [x] JSON parser: strict RFC 8259, exact line:col errors with
      human-readable messages ("Expected ',' or '}' after property value"),
      duplicate-key warning, a lazy DOM (byte ranges, decode on access),
      and a conformance test suite (JSONTestSuite cases).
- [x] JSON formatter: pretty-print (indent from settings) and minify as
      token-stream rewrites that keep key order and number literals.
      Applied as one undoable edit that keeps the cursor near its path.
- [x] YAML validation through Yams: multi-document, duplicate keys,
      tab-indentation errors, line:col messages; debounced, off the main
      actor.
- [x] YAML re-indent: CST-guided normalization (2 spaces by default, from
      settings), keeping comments, anchors, block scalars and flow style;
      enabled only when the document parses; golden-file tests.
- [x] Diagnostics pipeline: a `Diagnostic` model → gutter markers, squiggle
      underline, and a Problems popover (count in the status strip) with click-to-jump.
      The status bar's counts already read `ProblemsStore` (ADR 0013):
      fill it, and open the popover from the counts.
      Reused later by tofu validate.
- [ ] Format menu + editor strip: Validate, Format Document
      (Cmd-Shift-I), Minify (JSON), Re-indent (YAML), Fold All / Unfold All,
      Go to Key… (Cmd-Shift-O).
      *Done except Fold All / Unfold All, which stay disabled until Phase
      04's folding exists; no strip: the tools are in the Format menu and
      the editor's context menu (ADR 0026).*
- [x] Go to Key: a popover with fuzzy search over outline paths
      (`spec.template.spec.containers[0].image`), with values shown.
- [x] Search by key or value: a mode in the Go to Key popover
      (`key:`/`value:` prefixes or a toggle).
- [x] JSON inspector: an outline view over the lazy DOM (expand/collapse,
      copy path, copy value, filter), opened for files above 8 MB instead
      of the editor, and as an "Inspect" toggle for any JSON. It's built as
      a reusable component for the tofu views.
- [x] Kubernetes: a document list in the breadcrumbs for multi-doc YAML
      (`Deployment/api`, `Service/api`), with jump to document.
      *Done as a status bar item and popup, since there are no breadcrumbs
      (ADR 0026).*

## Acceptance criteria

- [ ] Broken YAML and JSON produce errors with correct line:col, and
      clicking them jumps there.
      *Positions verified by tests; the jump awaits a manual check.*
- [x] Formatting never drops YAML comments and never reorders JSON keys
      (verified by tests).
- [ ] A 50 MB JSON opens in the inspector and is navigable within a second
      or two.
- [ ] Go to Key works on a large Helm values file and a K8s bundle.

## Kickoff prompt

```
We're starting Phase 08 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md,
docs/decisions/0003-syntax-and-formats.md and docs/phases/08-yaml-json.md.
Propose a short plan, then implement. Build the JSON parser and the
formatters test-first. Tick boxes in the phase file, keep the build
warning-free, and give me a manual test checklist with sample broken files.
Don't commit until I ask.
```
