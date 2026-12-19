# ADR 0040: Plain-text Git and OpenTofu panes

**Status:** Accepted (2026-12-18). Replaces the root row of
[ADR 0019](0019-tofu-status-item-compact-tabs-and-root-row.md), the pane's
view switcher of [ADR 0025](0025-git-history-branches-and-streamed-remotes.md),
the state tree's filter field of
[ADR 0028](0028-opentofu-workspaces-and-state.md) and the workspace line's
profile switcher of
[ADR 0030](0030-aws-profile-switcher-in-the-opentofu-pane.md). Amends the
title row and terminal of [ADR 0039](0039-view-menu-and-always-on-terminal.md).

## Context

The Git pane was a small application: three tabs, a commit form, pinned
section headers and badges. The OpenTofu pane had icons, a filter field and
a footer. Neither looked like the file tree or the terminal beside them.
The user wanted each to read as a page of text, in the manner of Vim's
sidebars, and the pane's titles to match.

## Decision

- **Titles.** The terminal has a title row, TERMINAL, like the view's above
  it. There is no line under a title. The terminal's tab menu ("2/3 ▾")
  sits at its title's right end, and its text starts under the title.
- **Tree.** The root folder's row is gone, so the project's files and
  folders are the top level. Its menu button moved to the right end of
  the EXPLORER title; right-clicking that title creates files and folders
  in the project root.
- **OpenTofu page.** `Workspace: name ▾`, `AWS Profile: name ▾` (and
  `Root: name ▾` with several roots), a blank line, `Resources (N
  managed)` over a tree like the Files tree, a blank line, `Outputs (N)`
  over a bulleted `name: value` list. N leaves out data sources. Modules
  and resources both expand; a resource shows its id, up to six telling
  attributes and its provider. Tree and outputs are one table (`StateTree`)
  of flat rows (`TofuStateRows`), so they scroll together and large states
  stay cheap (ADR 0005). Sensitive values read *‹sensitive›* and never
  reach a row (ADR 0004). Searching state is the command palette's job.
- **Git page.** `Branch: name N ahead ▾` with a menu of branches, a blank
  line, then `Staged Changes (N)`, `Changes (N)` (untracked files among
  them, as U) and `Recent Commits` (15) as bulleted lists, with Merge
  Conflicts first when there are any.
- **Reviewing a commit.** Clicking a recent commit opens it in place: its
  files are listed under it and its detail shows in the editor area;
  clicking a file shows its diff. The open commit *is* the one in the
  editor area, so there is one state, and closing either closes both.
- **Committing** moved to a popup in the status bar popups' look (ADR
  0022): `c` in the pane, ⌥⌘C, or the button on the Staged Changes heading.
- **Keys.** With the Git page focused: `j` `k` move, Return or `o` opens,
  `s` stages, `u` unstages, Space flips, ⌫ discards, `c` commits. The
  editor still has standard Mac keys and no Vim mode.
- **History and Branches** keep their full views (filter, paging, incoming
  and outgoing; upstreams, deletion). They open in the page's place from
  the menus, with `‹ History` or `‹ Branches` leading back.

## Consequences

The pane has no filter for one root's state; the palette's state search
covers every root. Expanded modules and resources are kept in `TofuStore`,
so they survive a reload and a change of view, but not the window.
