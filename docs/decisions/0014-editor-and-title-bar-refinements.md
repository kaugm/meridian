# ADR 0014: Editor and title bar refinements

**Status:** Accepted (2026-12-13). Amends the title bar in
[ADR 0012](0012-title-bar-height-and-dividers.md) and the status bar and
blame line in [ADR 0013](0013-status-bar-sync-and-blame-line.md).

## Context

The user asked for a current-line band across the whole editor in a set
colour, the file's path moved from the status bar to the blame line with
even padding, more room around the title bar (the traffic lights sat too
close to the window's corner), no line under the side pane's title row,
and a "+" in the Explorer's title for new files and folders.

## Decision

- **Current line.** The band runs from the editor's left edge, across the
  gutter, to its right edge: `LineNumberGutter` draws the same band the
  text view does (`CodeTextView.currentLineBand`). In light mode it is
  sRGB (0.965, 0.973, 0.98) (since ADR 0016, (0.909, 0.917, 0.926));
  in dark mode ayu's
  `editor.lineHighlightBackground`.
- **Path row.** `BlameHeader` shows the file's path, then the blame, with
  6 points above and below. It shows for every text file; the blame part
  only in a git repository and for files that aren't large. The status bar
  no longer shows the path.
- **Title bar.** `TitleBar.extraHeight` is 8 points. `TrafficLights` also
  moves the close button to 16 points from the window's left edge,
  keeping AppKit's spacing between the three; tabs start 116 points in.
  Padding after the last tab, in full screen and at the right of the pane
  title row is 22 points.
- **Dividers.** The faint line under the title bar runs under the
  editor's tabs only; the side pane's title row has none, so it flows
  into the pane's content.
- **New item menu.** A "+" after the filter's magnifying glass in the
  Explorer's title opens New File… and New Folder… (the File menu's
  actions).

## Consequences

- Moving the traffic lights sideways relies on AppKit's private title bar
  layout, as the vertical move already did (ADR 0012).
