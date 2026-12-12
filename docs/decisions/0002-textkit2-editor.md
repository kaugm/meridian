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

## Consequences

Folding is the riskiest part of TextKit 2. Phase 04 starts with a spike, and
falls back to "fold by collapsing to a placeholder attachment" if
fragment-hiding is unstable.
