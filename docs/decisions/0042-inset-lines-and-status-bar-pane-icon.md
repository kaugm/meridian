# ADR 0042: Inset window lines and the pane icon in the status bar

**Status:** Accepted (2026-12-18). Replaces the panel button of
[ADR 0039](0039-view-menu-and-always-on-terminal.md) and the edge-to-edge
line of [ADR 0037](0037-full-width-tab-bar.md).

## Context

The lines under the title bar and above the status bar cut the window from
edge to edge, and the panel button was a large icon beside the tabs for
something used rarely. The user wanted shorter lines and a much smaller,
simpler icon among the window's status.

## Decision

- **Lines.** The line under the title bar and the one above the status bar
  take 96% of the window's width, centred
  (`PaneStyle.windowSeparatorFraction`). Other lines keep their width.
- **Pane icon.** The title bar has no panel button. The status bar's last
  item on the right, always shown, is an icon about 11 points wide: a
  window outline, its right part filled while the side pane shows and empty
  while it is hidden. A click toggles the pane, as ⌃⌘S does.

## Consequences

The title bar holds only the tabs and the + for New File.
