# ADR 0002: Own TextKit 2 editor wrapper

**Status:** Accepted (2026-12-12)

## Options considered

| Option | For | Against |
|---|---|---|
| SwiftUI `TextEditor` (AttributedString, macOS 26) | Pure SwiftUI | Slow on multi-MB text; no gutter, folding or custom highlighting control. |
| CodeEditSourceEditor | Fast start, tree-sitter included | Large dependency, its own opinions and update cadence. |
| STTextView | Solid TextKit 2 base | Still need to build highlighting and folding; an extra layer to learn. |
| **Own wrapper over NSTextView (TextKit 2)** | Full control, native behavior (undo, find bar, services, input methods), no big dependency | We build the gutter, folding and highlighting integration. |

## Decision

Own wrapper. `MeridianEditor` exposes a SwiftUI `CodeEditor` view backed by
`NSTextView` on TextKit 2, plus:

- a **line-number gutter** (ruler view) with markers for diagnostics, fold
  controls and git changes;
- **highlighting** applied as temporary rendering attributes from tree-sitter
  captures, only for the visible range plus a margin, updated incrementally
  on edit;
- **folding** through TextKit 2 layout-fragment hiding, with fold ranges
  from tree-sitter queries;
- the **native find bar** (`NSTextFinder`), undo manager, and standard Mac
  key bindings and input methods;
- **large-file mode** (above 8 MB): plain text, no live validation.

## Phase 03 findings (2026-12-12)

Measured with `Meridian --benchmark-editor` (release build, macOS 26.6),
in a real window, each keystroke including display:

| | Result |
|---|---|
| Open a 5 MB YAML file (263k lines) | 67–83 ms |
| Typing in its middle | median 1.8 ms, p95 2.5 ms per keystroke |
| Open a 50 MB log (large-file mode) | 120–126 ms |
| Typing in the 50 MB file | median 2.0 ms, p95 2.9 ms |
| Outside change → clean buffer reloaded / dirty buffer flagged | 130–160 ms |

What it took:

- **No-wrap mode must not use a non-tracking text container.** The usual
  recipe (`widthTracksTextView = false`, a horizontally resizable view)
  makes TextKit 2 lay out the whole document on every change: 4.6 s to
  open the 5 MB file and 450 ms per keystroke, even with a 900 pt
  container. The container always tracks the view; without wrapping the
  view is made as wide as the longest line, counted from the `LineIndex`.
- **The gutter is a view beside the scroll view**, not an `NSRulerView`,
  which belongs to the text view's TextKit 1 ruler machinery. It draws the
  visible layout fragments only.
- **TextKit 2 is enforced**: the view is built with
  `NSTextView(usingTextLayoutManager: true)`, the code never touches
  `layoutManager` (which would switch it to TextKit 1), and
  `willSwitchToNSLayoutManagerNotification` asserts in debug builds. A
  unit test and the benchmark check `textLayoutManager` is still in place
  after editing, reconfiguring and drawing.
- **`FileWatcher` ignores attribute changes**: reading a file to compare it
  updates its access time, which re-triggered the watcher forever.

## Consequences

Folding is the riskiest part of TextKit 2. Phase 04 starts with a spike, and
falls back to "fold by collapsing to a placeholder attachment" if
fragment-hiding is unstable.
