# ADR 0035: The side pane floats as a card; the focused tab is underlined

**Status:** Accepted (2026-12-16). Changes the window layout in
REQUIREMENTS, the divider placement of
[ADR 0012](0012-title-bar-height-and-dividers.md), the title row of
[ADR 0014](0014-editor-and-title-bar-refinements.md) and the selected-tab wash for
editor tabs.

## Context

The user asked for a "V3" look: the right pane as a card floating over
the editor, a shorter line under the title bar, an underline instead of
a wash for the focused editor tab, and a close button on every tab.

## Decision

- **Floating card.** The title bar, with the editor's tabs, spans the
  whole window. The side pane no longer sits beside the editor: it
  floats over the editor's right side, inset 8 points from its top,
  right and bottom edges, in a shape with 10-point continuous corners,
  the flat pane background, a one-point `PaneStyle.divider` border and a
  soft shadow. Its title row (40 points) is the top of the card and no
  longer drags the window. The card's left edge keeps the drag to
  resize it; the visible divider line is gone. The editor runs under
  the card.
- **Line under the title bar** is the same colour and thickness as
  before but spans 95 % of the title bar's width, centred, so it stops
  short of both window edges.
- **Focused editor tab**: a one-point underline along that line, as wide
  as the tab, in `PaneStyle.tabHighlight`: ayu's orange in light mode
  (the status bar's language name colour, `Ayu.keyword`) and ayu's blue
  (`Ayu.entity`) in dark mode. Unfocused tabs are plain text; no tab has
  a wash. The pane's mode chips keep theirs.
- **Close button on every tab**, always visible; unsaved tabs show a dot
  there that turns back into the cross on hover.

## Consequences

Text at the editor's right edge can sit under the card while the pane
shows; hiding the pane (Control-Command-S) reveals it.
