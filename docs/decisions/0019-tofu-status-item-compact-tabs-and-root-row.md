# ADR 0019: Tofu status item, compact tabs while searching, a root row

**Status:** Accepted (2026-12-13). Amends the status bar of
[ADR 0016](0016-tofu-tab-and-quiet-status-bar.md), the search field's
width of [ADR 0015](0015-pane-switcher-search-and-tofu-item.md) and the
title bar icons of [ADR 0018](0018-claude-code-title-bar.md).

## Context

Another round of refinements from the user. Without an OpenTofu item the
status bar said nothing about OpenTofu, the app's main subject. The search
glass and the panel button were faint next to the tabs' text, and the
panel button read smaller than the glass. The open search field was a
fixed 350 points however much room the title bar had. The tree didn't say
which folder it showed, and nothing marked the row under the pointer.

## Decision

- **OpenTofu status item.** In projects with OpenTofu configuration
  (`TofuDetection`) the status bar shows the cube and the workspace,
  "default" or the viewed workspace in orange (`TF_WORKSPACE`), before
  the AWS profile. Like the AWS profile it only reports (ADR 0016 still
  holds): the OpenTofu tab in the pane's title row opens the pane.
- **Darker, larger icon buttons.** The search glass and the panel button
  use `TitleBar.iconColor` (primary at 75%) instead of `.secondary`, and
  both fit `TitleBar.iconSize`, now 18 points (was 16, ADR 0018).
- **Compact tabs while searching.** While the search field is open the
  editor's tabs are their file icons alone in 28-point squares (the
  unsaved dot in the corner, the name in the tooltip), and the field
  fills the rest of the title bar, at least 260 points.
- **Root folder row.** Above the tree, a row with the open folder icon
  and the project folder's name in semibold, aligned with the depth-zero
  rows. It stays put while the tree scrolls; its context menu acts on the
  project root.
- **Full-width hover.** The row under the pointer in the tree, the root
  row and text search lines get `PaneStyle.hover` (the selection wash at
  55%) edge to edge. The table tracks the pointer with one tracking area
  and re-checks on scroll and row changes, since reused row views miss
  their own enter and exit events.

## Consequences

- The selection stays an inset rounded wash, drawn over the hover.
- With many tabs open the compact tabs scroll sideways, as full tabs do.
