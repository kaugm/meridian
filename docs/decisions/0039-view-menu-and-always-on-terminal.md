# ADR 0039: One view menu in the side pane, and a terminal that always shows

**Status:** Accepted (2026-12-18). Replaces the pane's tabs, the hideable
halves and the minimal prompt of [ADR 0036](0036-flush-split-side-pane.md),
and the panel button's place in [ADR 0037](0037-full-width-tab-bar.md).

## Context

The pane's tabs came and went with what it showed, the terminal could be
hidden on its own, and its prompt was Meridian's rather than the user's.
The user wanted one label that says what the pane shows, a terminal that is
always there with their own prompt, and more room around both.

## Decision

- **View menu.** The pane's title row holds one label, the showing view's
  name in capitals with a caret (EXPLORER ▾, GIT ▾, OPENTOFU ▾). Clicking
  it opens a menu right under it, in the popups' look (ADR 0022), that
  always lists all three views with a checkmark on the showing one. The
  viewed OpenTofu workspace stays beside the label in orange.
- **Terminal always shows** under the view whenever the pane does. ⌘J is
  gone; ⌃` only moves focus between the terminal and the editor; ⌘1–⌘3
  show a view and no longer hide it. ⌃⌘S hides the whole pane, terminal
  included, and its shells keep running.
- **Last tab.** Closing it, or exiting its shell, starts a fresh shell in
  its place. A last shell that never reached a prompt keeps its tab with
  the exit banner, so a broken shell isn't restarted forever. The shell
  that starts with a window doesn't take focus from the editor.
- **The user's prompt.** The shell keeps the `PS1` its startup files set.
  The Minimal prompt setting and `MERIDIAN_PROMPT_COLOR` are removed.
- **Padding.** The view gets 10 points either side and 8 above and below,
  on top of its own; the terminal's inset goes from 16 to 24 points.
- **Panel button** is always the last control in the title bar, after the
  + for New File, whether the pane shows or not.

## Consequences

`ProjectState.terminalVisible` is no longer saved; a window saved with only
the terminal showing opens with the pane showing. Every window that shows
its pane runs at least one shell.
