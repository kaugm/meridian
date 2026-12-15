# ADR 0006: A flat pane layout with the terminal on the right

**Status:** Accepted (2026-12-13). Its layout (three columns, title bar
toggles, mode icons in the sidebar) is superseded by
[ADR 0007](0007-single-side-pane.md); the flat look stays.

## Context

The project window started as a `NavigationSplitView`: on macOS 26 that is
a floating, translucent sidebar beside the editor, with the terminal in a
bottom panel under the editor. In use it read as several stacked surfaces.
The target look is the user's VS Code setup (explorer left, editor in the
middle, terminal in a secondary side bar on the right), only simpler: one
flat surface split by hairlines, like vtx's panes.

## Decision

- The window lays out its own panes in an `HStack`: sidebar, editor area,
  terminal pane. All three share one background (the editor's
  `textBackgroundColor`) and are split by 1-point `PaneSeparator`s that
  can be dragged a few points either side of the line. Tab strips and
  the status strip use the same background; the selected tab gets a faint
  fill instead of a lighter colour.
- The terminal is only ever on the right. `ProjectState` stores
  `terminalVisible` and `terminalWidth` (the old `bottomPanelVisible`
  still decodes into `terminalVisible`; the old height is dropped).
- Sidebar visibility is ours too: View › Show/Hide Sidebar (Control-Command-S)
  and a title bar button replace the system's `SidebarCommands`, which act on
  a split view that no longer exists. Command-J shows or hides the terminal.
- The title bar uses the compact unified style and holds only the
  sidebar toggle and the terminal toggle. The file filter is a magnifying
  glass after the sidebar's mode icons; clicking it (or Shift-Command-O)
  swaps the whole row for the field, and its x, Escape, or focus leaving
  it empty brings the icons back. (It started in the title bar, centred
  and half the window wide; it moved so the title bar stays empty.) The
  Git and Tofu mode icons are drawn (`ModeGlyph`) after VS Code's
  source-control icon and OpenTofu's cube, which SF Symbols lacks. It shows no title (the window keeps one for the Window
  menu and Mission Control) and no branch, AWS profile or tofu workspace
  menus: each feature's status and actions live in its sidebar pane. A
  pane's context menu lists the same actions as its menu-bar menu, from
  one list (`MeridianCommands.actions(for:)`). The AWS credential warning
  (ADR 0004) moved from the toolbar to the top of the AWS pane, with an
  orange dot on the AWS mode icon so it stays in sight.
- The Files pane has no footer, and no buttons except a menu icon on
  the project root row, always shown, whose menu holds New File, New
  Folder, Refresh, Collapse All and Reveal in Finder (amended
  2026-12-14). Dotfiles always show (the
  per-project Show Hidden Files toggle is gone; `.git` and `.DS_Store`
  stay hidden); Show Ignored Files is in the View menu and the tree's
  context menu. File operations are shortcuts: New File (Command-N), New
  Folder (Shift-Command-N), Rename (Command-R), and Move to Trash
  (Command-Delete, handled by the tree itself so the editor and terminal
  keep the key), and are in the File menu and the context menu.
- *(Indent guides removed by [ADR 0008](0008-theme-and-file-icons.md).)*
  Open folders get a hairline indent guide under their chevron, running
  down their contents, as in VS Code. The terminal pane's header holds
  only its tabs and the new-tab button: the title bar's terminal toggle
  is the one way to hide it, so there is no second toggle beside it.
- Launching with nothing to open reopens the most recently opened folder
  that still exists (after window restoration, which wins); so does a Dock
  click with no window. The welcome window shows only when there is none.

## Consequences

- Command-N no longer has a meaning to lose: the File menu already
  replaced New Window. New items go in the tree's selected folder, or the
  selected file's folder, or the root.
- Later phases put the branch, profile and workspace lines at the top of
  their panes instead of in the toolbar (phase files 06, 07, 09, 10).
- Widths are clamped so the editor keeps 280 points; a narrow window
  squeezes the panes without forgetting their stored widths.
- Hosting AppKit views side by side in one SwiftUI hierarchy exposed two
  bugs that the split view had partly hidden, fixed with this change: the
  line-number gutter filled its whole dirty rect without clipping (views
  don't clip by default since macOS 14) and painted over the editor text,
  tab strip and sidebar; and the terminal view got a null frame from
  insetting its container's empty bounds, so it never showed.
- Tree rows set their names as attributed strings, whose default
  paragraph style wraps: long names spilled a second line over the next
  row. The name now carries a middle-truncating paragraph style, and a
  highlighted row recolours its name, icon and filter matches.
- With the terminal now running at launch, a shell forked by SwiftTerm
  could inherit `Exec`'s pipe ends and keep them open, so git calls (the
  file tree's first listing) never finished. `Exec` pipes are now
  close-on-exec.
