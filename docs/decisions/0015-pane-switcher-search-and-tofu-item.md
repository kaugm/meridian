# ADR 0015: Pane switcher, one search field, and a Tofu status item

**Status:** Accepted (2026-12-13); the Tofu status item and the AWS
item's click are replaced by [ADR 0016](0016-tofu-tab-and-quiet-status-bar.md).
Amends the status bar, pane titles and
file filter of [ADR 0007](0007-single-side-pane.md) and the terminal's
title row of [ADR 0011](0011-terminal-tab-switcher.md).

## Context

The status bar's Files and Tofu mode icons and its terminal toggle
repeated what the side pane's title row already said, and switching
between the Explorer and the terminal meant looking down at the status bar
and then back up at the pane. A text search was due, and a second
magnifying glass beside the Explorer's filter would have been two entry
points for one idea. The Tofu pane (Phases 10 and 11: roots, workspaces, a
state tree with thousands of resources, the inspector and plans) is too
much for a popover, but needed a way in once its status bar icon was gone.

## Decision

- **The pane's title row switches the pane.** It shows the current mode's
  name and icon ("Explorer", "Source Control", …) beside the terminal's
  tab switcher. The one showing sits on the selected-tab wash, like an
  editor tab; the other is plain secondary text. Clicking the other one
  shows it; clicking the terminal's switcher while it shows opens its tab
  menu as before (ADR 0011). Clicking the mode while it shows does
  nothing, so the pane never hides under the pointer.
- **One button hides the pane.** `sidebar.right` (View › Show/Hide Side
  Pane, Control-Command-S) sits at the far right of the pane's title row.
  While the pane is hidden it moves to the far right of the editor's
  title bar, so it is always at the window's top right. Showing the pane
  again brings back what it showed (`ProjectModel.togglePane`; remembered
  per window, not saved). Command-1…4 and Command-J are unchanged.
- **No mode icons in the status bar.** The Git branch, the AWS profile
  and the new Tofu item open their panes; the title row reaches the
  Explorer and the terminal.
- **Tofu status item.** In projects with OpenTofu configuration (any
  `*.tf` or `*.tofu` within four levels, outside `.terraform`, `.git` and
  `node_modules`: `TofuDetection`), the status bar shows the cube and the
  workspace: "default", or "staging · viewing" in orange while the window
  views a workspace through `TF_WORKSPACE` (ADR 0004), since terminals
  opened earlier may be on another. Clicking it opens the Tofu pane,
  which stays the full pane Phase 10 describes. Switching workspaces
  stays in the pane, where viewing and switching can be explained.
- **One search field.** A magnifying glass at the far right of the
  editor's title bar expands into a 330-point field with a Files | Text
  scope switch. Files filters the Explorer's tree by fuzzy name match, as
  the filter did. Text lists matching lines, grouped by file, in the
  tree's place, with Match Case and Regular Expression toggles; clicking a
  line opens the file with the caret on the match. Command-P opens the
  field on Files (replacing Shift-Command-O; Meridian has no Print),
  Shift-Command-F on Text, the glass in the last scope used, and Tab in the
  field flips the scope, keeping the query. Typing brings the Explorer up,
  since the results are there. Escape or the x closes the field and brings
  the tree back.
- **Text search engine.** `MeridianCore.TextSearch` searches the same file
  list the name filter uses (`FileIndex`, with the window's hidden and
  exclude rules), reads files off the main actor, skips files over 2 MB
  and binary files (a NUL in the first 8 KB, as git decides), and stops at
  1,000 matches. Plain text and regular expressions both go through
  `NSRegularExpression`. It runs 250 ms after typing stops and again when
  files change.

## Consequences

- The status bar has no icon-only controls left; `StatusBar.iconSize`
  now sizes the title bar's and pane's icon buttons.
- A command palette (Command-Shift-P) would be a separate overlay;
  Command-P is now Search Files, which is how VS Code users expect it.
- Text results are a lazy SwiftUI stack capped at 1,000 rows; ADR 0005's
  AppKit table remains the rule for the tree's 10k-row lists.
- Before Phase 10 the Tofu item can only show the viewed workspace or
  "default"; Phase 10 adds the real workspace from `tofu workspace show`
  and the "init needed" and "planning" states.
