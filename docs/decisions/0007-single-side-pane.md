# ADR 0007: One side pane, tabs in the title bar, a status bar for controls

**Status:** Accepted (2026-12-13). Supersedes the layout parts of ADR 0006.
The status bar's mode icons, the pane titles and the filter field are
amended by [ADR 0015](0015-pane-switcher-search-and-tofu-item.md).

## Context

ADR 0006 gave the window three columns: sidebar on the left, editor in the
middle, terminal on the right, with toggles in the title bar and the mode
icons in the sidebar's top row. The user asked for a further-reduced
layout: everything that isn't the editor in one pane on the right, the
editor's tabs in the title bar, and every control that changes the UI in a
thin status bar.

## Decision

- **One side pane, on the right.** It holds either the current mode's
  content (Files, Git, Tofu or AWS) or the terminal, whichever was chosen
  last, at the pane's full height: the terminal is one more thing the pane
  shows, not a section under the mode. Choosing the one that shows hides
  the pane. `ProjectState` stores one `paneWidth`; `sidebarWidth` is
  dropped and an old `terminalWidth` becomes the pane width. (A first
  version split the pane between mode and terminal with a draggable
  hairline and a stored `terminalFraction`; the user found the terminal
  too short, so it was dropped. A stored state with both showing opens on
  the terminal.)
- **Tabs in the title bar.** The project window uses `.hiddenTitleBar`
  and draws its own row (`TitleBar`) at the system title bar's height,
  after the traffic lights. Each tab is the file's type icon and name. The
  selected tab sits on a rounded wash of the accent (ADR 0008; at first a
  faint grey fill with a hairline border); the others have no box and
  read as plain title bar text. Empty space drags
  the window, and a double-click there follows the system's
  zoom/minimize setting. The tabs stop at the side pane: the title bar
  over the pane holds the pane's title (see below), and the divider
  between editor and pane runs up through the title bar (drawn as a
  hairline at first; invisible since ADR 0010). One editor shows
  one file at a time; there are no split editors.
- **A thin status bar for controls** (`StatusBar`, 28 points since
  ADR 0010, full
  width). Left: the Git branch (read from `HEAD` by `GitHead` and reread
  when the git folder changes; clicking it shows the Git pane), the AWS
  profile the window uses ("default" when none is chosen; clicking it
  shows the AWS pane), then line, column and selection, then who last edited the
  caret's line (`git blame` of the buffer's text, kept per file and
  rerun after edits or a change in the git folder). Right: the selected
  file's path relative to the project folder, its language, indentation,
  encoding and line endings, then the Files and Tofu mode icons and the
  terminal toggle (Git and AWS have none: the branch and profile on the
  left open those panes), each fitted to the same 13-point square (`StatusBar.iconSize`). Choosing the mode that is
  already showing hides the pane's top section, as VS Code's activity
  bar does. The AWS credential dot (ADR 0004) sits on the status bar's
  AWS profile.
- **Pane titles.** The pane's title row (`PaneHeader`) sits in the title
  bar, level with the editor's tabs and as high: the pane's name in bold,
  aligned left (ADR 0008)
  (Explorer, Source Control, OpenTofu, AWS, Terminal). The Explorer's row
  has the file filter's magnifying glass at the far right; it expands into
  the filter field, which takes the row while open. The Terminal's row has
  New Terminal there; the terminal's own tab row stayed under it, inside
  the pane, until ADR 0011 replaced the row's title and the tab row with
  a tab switcher.
- **No separator under the title bar.** The tabs run straight into the
  editor and pane on the one flat background; a hairline remains above
  the status bar (and, until ADR 0010, between the editor and the pane).

## Consequences

- The title bar no longer has any buttons; View › Show/Hide <mode>
  (Control-Command-S) and Show/Hide Terminal (Command-J) remain in the
  menu bar, and Command-1…4 toggle modes like the status bar icons.
- The editor area is only text and its banners; its old tab strip and
  status strip are gone.
- Reading `HEAD` directly is a deliberate exception to running git through
  `Exec`: it is one small file and runs on every git folder change. Phase
  06's git adapter can replace it.
