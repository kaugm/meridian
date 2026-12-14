# ADR 0017: Scrolling blame line, no AWS pane, a native title bar height

**Status:** Accepted (2026-12-13). Amends the blame strip of
[ADR 0014](0014-editor-and-title-bar-refinements.md), the pane title row,
pane button and title bar height of
[ADR 0016](0016-tofu-tab-and-quiet-status-bar.md), the title row actions
of [ADR 0015](0015-pane-switcher-search-and-tofu-item.md) and the
feature menus of [ADR 0006](0006-flat-pane-layout.md).

## Context

The user asked for another round of refinements. The path and blame strip
stayed pinned above the editor while the code scrolled under it. The pane
button still didn't look like Claude Code's. The pane's first tab named
whichever mode showed last, so after the AWS or Git pane the file tree
had no tab. The status bar's format menus were drawn in a smaller font
than its text. The terminal tab truncated short folder names. The
Explorer's and the terminal's "+" buttons, and the Git, Tofu and AWS
menu-bar menus, were clutter. And the zoom button sat higher than close
and minimize.

The zoom button: on macOS 26 `_NSThemeZoomWidget` takes a new frame for
a moment, then refuses any further move and goes back to AppKit's
position. It never accepts a horizontal move. So moving the traffic
lights by hand (ADR 0012, ADR 0014) can't keep the three in line.

## Decision

- **The blame line scrolls with the code.** `CodeEditorView.headerView`
  puts a view inside the text view at the top of the document and grows
  the text container's top inset by its height. The gutter's numbers
  follow the container's origin, so they move down with the text. The app
  hosts `BlameHeader` there (one `NSHostingView`, moved between buffers'
  editors).
- **No AWS pane.** `SidebarMode.aws` is gone; saved state on it opens on
  Files. The status bar's AWS item still shows the profile and the
  credential dot, and its tooltip carries the credential warning. Phase 09
  decides where choosing a profile and SSO login go.
- **The Explorer is always the first tab.** Source Control has a tab
  only while the Git pane shows (status bar branch, Command-2). OpenTofu
  keeps its own tab. Command-1…3 toggle the three modes.
- **No "+" buttons in the pane's title row.** New File, New Folder and
  New Terminal Tab are in the menus, the tree's context menu and the
  terminal tab's menu. Only the panel button is at the right.
- **Terminal tab width.** The switcher has a higher layout priority than
  the other tabs and the drag space, so it shows its folder's whole name
  until the row runs out of room.
- **Pane button.** `ModeGlyph.panelRight` copies the "SidebarRight" glyph
  in Claude Code's icon font: a 12 by 10 rounded rectangle and a short
  vertical bar inside it near the right edge, not a full-height divider.
- **One status bar text size.** Its menus use the button menu style with
  plain buttons, so their labels are SwiftUI text in `StatusBar.fontSize`
  (11 points) like everything else, not AppKit's smaller mini control font.
- **No Git, Tofu or AWS menus** in the menu bar. Their actions are in
  their panes' context menus. Go, Window and the standard menus stay.
- **Native title bar height** (replaced by
  [ADR 0018](0018-claude-code-title-bar.md): the toolbar made the drawn
  title bar taller than AppKit's, so the tabs sat below the traffic
  lights). Each project window gets an empty unified
  `NSToolbar` (titles hidden), so AppKit's title bar is 52 points high
  and AppKit itself centres the traffic lights, set in a little from the
  corner. `TrafficLights` and `TitleBar.extraHeight` are gone; the drawn
  title bar takes the system's height (46 points in full screen).

## Consequences

- The title bar is 6 points taller than ADR 0016's 46.
- Nothing depends on AppKit's private title bar layout any more.
- The Git, Tofu and AWS actions' shortcuts (⌥⌘C, ⌥⌘P, ⌥⌘A, …) are not in
  the menu bar, so they don't work as global shortcuts. They are disabled
  placeholders until their phases, which decide how to bring them back.
- Clicking above the first line no longer puts the caret on it: that
  space is the blame line now.
