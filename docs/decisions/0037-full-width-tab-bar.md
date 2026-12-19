# ADR 0037: The tab bar spans the window, and the path row is only the path

**Status:** Accepted (2026-12-18). Changes where the side pane starts in
[ADR 0036](0036-flush-split-side-pane.md), drops the blame from the path
row of [ADR 0013](0013-status-bar-sync-and-blame-line.md),
[ADR 0014](0014-editor-and-title-bar-refinements.md) and
[ADR 0017](0017-scrolling-blame-and-no-aws-pane.md), and moves the first
tab further right than [ADR 0018](0018-claude-code-title-bar.md) had it.

## Context

The editor's tabs shared the top of the window with the side pane's title
row, so a wide pane left them little room. The unsaved dot was small, grey
and gone as soon as the pointer was on the tab, and the first tab sat close
to the window's buttons. The user also no longer wanted to see who last
edited the caret's line.

## Decision

- **Full-width title bar.** The tabs' bar spans the window. The editor and
  the side pane both start under it; the pane keeps its own 44-point title
  row, which no longer drags the window.
- **Dragging.** The tabs' scroll view is only as wide as its tabs, and
  at least 40 points stay empty, so the bar can always drag the window.
- **Unsaved dot.** 8 points, in `PaneStyle.tabHighlight`, in the close
  button's place. Only the pointer on the button itself brings the cross
  back.
- **First tab** starts 104 points in (was 88), 27 after the zoom button.
- **New file button.** A + at the very right of the title bar runs New
  File… (Command-N). The panel button, while the pane is hidden, sits
  before it.
- **Search field.** Open, it ends about where the side pane starts, so its
  replace row and palette list hang over the editor, not the pane's tabs.
- **Path row.** Only the file's path (`FilePathHeader`). `git blame` is no
  longer run, and its parser is removed.

## Consequences

The pane is 44 points shorter. Who changed a line is now found through the
file's history.
