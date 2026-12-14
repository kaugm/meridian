# ADR 0021: Sticky folder headers in the file tree

**Status:** Accepted (2026-12-13). Adds to the tree of
[ADR 0005](0005-file-tree-view.md).

## Context

Scrolled deep into a large expanded folder, the tree showed only file
rows; nothing said which folder they were in. The user asked for opened
folders to stick at the top while scrolling, as VS Code's sticky scroll
does.

## Decision

- **Which folders.** A folder sticks while its row has scrolled up past
  its slot and some of its contents are still in view. Slots stack
  downwards, outermost folder first. When the deepest pinned folder's
  contents end, its header is pushed up by the next row and slides under
  its parent rather than vanishing. At most seven headers, and never more
  than 40% of the pane. The rule lives in `MeridianCore.StickyFolders`, a
  pure function of the flat rows and the scroll offset, with unit tests;
  it finds a row's parents by depth alone, so it works on filtered rows
  too.
- **Drawing.** `StickyFolderHeader` floats inside the tree's scroll view,
  over the rows and under the scroller, redrawn on clip view bounds
  changes. Each header is the tree's own `FileCellView` on the pane's
  opaque background, so it looks like the row it stands for, with the
  tree's hover and selection washes and a faint divider under the stack.
  Rows hidden under the headers aren't hovered.
- **Interaction.** Clicking a header scrolls its folder's row to where
  the header was and selects it; its chevron collapses the folder (and
  then scrolls it there too, since its contents may have been all that
  was in view); right-click shows the folder's context menu. A row
  selected by keyboard or reveal is scrolled out from under the headers.

## Consequences

- Rows are a fixed 24 points (`FileTreeTable.Coordinator.rowHeight`);
  variable row heights would need the geometry to take row rects.
- Working out the parents walks back through the rows, at worst a whole
  10k-entry folder per scroll event: integer comparisons, well under a
  millisecond.
