# ADR 0036: The side pane sits flush with the editor, split over the terminal

**Status:** Accepted (2026-12-16). Replaces the floating card of
[ADR 0035](0035-floating-pane-card-and-underlined-tabs.md) and the
95 % line under the title bar; changes the one-or-the-other pane of
[ADR 0007](0007-single-side-pane.md), the title row of
[ADR 0015](0015-pane-switcher-search-and-tofu-item.md) and the terminal
switcher of [ADR 0011](0011-terminal-tab-switcher.md). Drops file type
icons from the tree ([ADR 0008](0008-theme-and-file-icons.md)); the
editor's tabs keep theirs.

## Context

The user wanted the right pane to read as a continuation of the editor's
canvas, in a Vim-like minimal style, rather than a sidebar or a floating
card: the same background, hairline separators, a title row that matches
the tab bar, an icon-free tree and a borderless terminal under it.

## Decision

- **Flush pane.** The pane sits beside the editor again, on the editor's
  background, behind a one-point `PaneStyle.divider` line that drags to
  resize it. Its title row is as high as the title bar (44 points) and
  has the same one-point line under it; both lines now run edge to edge,
  so they meet at the divider as one line across the window.
- **Split.** The mode's content (Files, Git, OpenTofu) is at the top and
  the terminal under it, separated by a one-point line that drags to set
  the terminal's share of the height (`ProjectState.terminalFraction`,
  15–85 %, 40 % by default, saved per project). Either half can be
  hidden (⌘1–⌘3 toggle the mode, ⌘J the terminal) and the other fills
  the pane; ⌃⌘S hides and restores both.
- **Title row as view switcher.** Plain lowercase SF Mono names, `files`,
  then `git` while the Git pane shows, then `tofu` in OpenTofu projects
  (with the viewed workspace in orange), the showing one in the text
  colour and underlined in `PaneStyle.tabHighlight`, like the focused
  editor tab. No icons, no washes. The terminal no longer has a tab here.
- **Tree.** No file type icons: files are their names alone, folders
  keep the outline folder icon and a small chevron. A faint one-point
  indent guide runs under each ancestor's chevron. Names are muted
  (secondary label colour) except the selected row's, which follows the
  editor's tab. Git status is only the letter (M, A, U, D) or a dot for
  folders, in dim grey in a fixed column at the right edge; names are no
  longer tinted by status.
- **Terminal.** No header and no scroller (SwiftTerm's scroller and
  overlay knob are removed as it adds them). The shell is inset 16 points
  on every side and uses the terminal font, which defaults to the
  editor's. With several tabs, a small muted "2/3 ▾" in the top right
  margin opens the tab menu; the current tab's title is no longer shown.
- **Minimal prompt.** Settings › Terminal › Minimal prompt (on by default)
  replaces the shell's prompt with a single `❯` in `tabHighlight`, passed
  to the shell as `MERIDIAN_PROMPT_COLOR` (validated `#RRGGBB`) and set by
  the integration script at the first prompt, after the user's startup
  files; zsh turns it red after a failed command. Prompt frameworks that
  redraw the prompt each time still win, and fish keeps its own prompt.
  The colour is fixed when the tab starts, so a theme switch shows in new
  tabs only.

## Consequences

The editor no longer runs under the pane. Projects saved with the
terminal showing now open with the mode above it, since the two can
show together. Turning the prompt off needs a new terminal tab.
