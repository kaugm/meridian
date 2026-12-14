# ADR 0016: OpenTofu tab, a quieter status bar, a larger title bar

**Status:** Accepted (2026-12-13). Amends the Tofu status item and the
AWS item of [ADR 0015](0015-pane-switcher-search-and-tofu-item.md), the
current-line colour of [ADR 0014](0014-editor-and-title-bar-refinements.md)
and the title bar height of [ADR 0012](0012-title-bar-height-and-dividers.md).

## Context

Clicking the AWS profile or the Tofu workspace in the status bar swapped
the side pane's content, which surprised the user when they only meant to
read it. OpenTofu is the app's main subject in infrastructure repos, and
reaching its pane through a status bar item or Command-3 hid it. The
current-line band was too faint to find, the title bar's tabs and icons
felt small, and the pane's `sidebar.right` symbol, with its list lines,
looked busier than the panel button in Claude Code the user works beside.

## Decision

- **OpenTofu is a tab in the pane's title row.** Between the main mode's
  tab and the terminal's switcher, in projects with OpenTofu
  configuration (`TofuDetection`), and whenever the Tofu mode shows (so
  Command-3 always has a tab to select). The first tab names the mode
  shown last other than OpenTofu (`ProjectModel.mainMode`, not saved).
  While the window views a workspace through `TF_WORKSPACE` (ADR 0004)
  the tab reads "OpenTofu · staging" with the workspace in orange, the
  warning the status bar item carried.
- **The status bar reports; it doesn't switch.** The Tofu item is gone.
  The AWS profile is a plain label, the first item on the right, before
  the caret and the format menus; it keeps the credential dot. The Git
  branch still opens the Git pane and the sync item still syncs.
- **Current line.** In light mode sRGB (0.909, 0.917, 0.926).
- **Title bar.** `TitleBar.extraHeight` is 14 points (was 8). Tabs, the
  pane's mode and OpenTofu tabs and the terminal switcher are 26 points
  high (`TitleBar.itemHeight`, was 22) with 12.5-point names
  (`itemFontSize`, was 11.5); icon buttons fit 15 points
  (`TitleBar.iconSize`, was `StatusBar.iconSize`, 13). The search field
  grows to 350 points to match.
- **Pane button** (redrawn by ADR 0017). `ModeGlyph.panelRight`: a rounded window outline with
  one vertical divider two-thirds across, no list lines, as Claude Code
  draws its panel toggle. The menu item uses it too.

## Consequences

- Only the Git branch and sync item in the status bar act on a click.
- With no OpenTofu configuration the title row has two tabs, as before.
- Phase 10 puts the real workspace (`tofu workspace show`) and the "init
  needed" and "planning" states on the OpenTofu tab rather than the
  status bar.
