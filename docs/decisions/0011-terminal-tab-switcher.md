# ADR 0011: A tab switcher in the terminal's title row

**Status:** Accepted (2026-12-13). Amends the terminal's title row in
[ADR 0007](0007-single-side-pane.md).

## Context

The terminal pane had two rows above the terminal: the pane's title row in
the title bar ("Terminal" and New Terminal), then a 30-point row of
terminal tabs with a hairline under it. The user found the extra row
cluttered and wanted the terminal to start right under the title bar. Two
mockups were compared: the tabs moved into the title row, styled like the
editor's tabs, or a single drop-down switcher there. The user chose the
switcher.

## Decision

- **No terminal tab row.** The terminal fills the pane under the title
  row; the stale or exited banner (ADR 0004) still appears above it when
  it applies.
- **A switcher in place of the title.** The terminal's title row shows the
  selected tab as a selected editor tab looks (its icon and title on the
  rounded `PaneStyle.selectedTab` wash, in the chrome font) with a
  chevron, and "2/3" beside it when there is more than one tab. New
  Terminal stays at the far right. A tab started with another AWS profile
  shows an orange warning triangle as its icon.
- **The menu.** Clicking the switcher opens an `NSMenu` under it: every
  tab, with a checkmark on the current one and the warning icon on stale
  ones, then Rename Tab…, Close Tab and New Terminal Tab (Command-T).
  Rename moves here from double-clicking a tab. The menu is AppKit
  because a SwiftUI `Menu` draws its label as a pop-up button and drops
  the tab styling.
- **No per-tab shortcuts.** Command-1…4 already toggle the modes, so tabs
  get no numbered shortcuts; Shift-Command-[ and Shift-Command-] still
  switch tabs while the terminal has focus.

## Consequences

- The terminal gains about 31 points of height.
- How many tabs are open shows only as the count, and only the current
  tab's state (running, ended, stale) shows at a glance; the others' show
  in the menu.
