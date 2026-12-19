# ADR 0042: Inset window lines and the pane icon in the status bar

**Status:** Accepted (2026-12-18). Replaces the panel button of
[ADR 0039](0039-view-menu-and-always-on-terminal.md) and the edge-to-edge
line of [ADR 0037](0037-full-width-tab-bar.md). The tabs and the + have
since moved under the title bar, and the first tab, the tree's git dots and
the editor's gutter keep to the same insets ([ADR 0045](0045-tab-bar-under-an-empty-title-bar.md)).

## Context

The lines under the title bar and above the status bar cut the window from
edge to edge, and the panel button was a large icon beside the tabs for
something used rarely. The user wanted shorter lines and a much smaller,
simpler icon among the window's status.

## Decision

- **Lines.** The line under the title bar and the one above the status bar
  take 95% of the window's width, centred
  (`PaneStyle.windowSeparatorFraction`; 96% at first, then 94%). Other lines keep
  their width.
- **Edge controls.** The status bar's first and last items, the title
  bar's + and the right end of the side pane's title rows (the Explorer's
  menu icon, the terminal count) start and end where those lines do: 2.5% of
  the window's width in from its edges (the `windowEdgeInset` environment
  value). It is not padding around the whole window: the traffic lights,
  tabs, editor, tree and terminal keep their own insets, so the content
  doesn't lose width as the window grows.
- **Terminal line** (added 2026-12-19). The line over the terminal starts
  at the side pane's divider and ends at the same inset on the right. It
  still drags across the pane's whole width.
- **Views in the editor area** (added 2026-12-19). A diff, a commit, a
  plan and its output, a state resource and the JSON inspector keep their
  headers, lines, text and change bars to the same inset on the left, and
  on the right too while the side pane is hidden; beside the pane they end
  12 points from its divider (the `editorInsets` environment value,
  applied with `.editorInset()`). Washes behind rows still start at the
  window's edge, as the editor's current-line band does.
- **Pane icon.** The title bar has no panel button. The status bar's last
  item on the right, always shown, is an icon about 11 points wide: a
  window outline, its right part filled while the side pane shows and empty
  while it is hidden. A click toggles the pane, as ⌃⌘S does.

## Consequences

The title bar holds only the tabs and the + for New File.
