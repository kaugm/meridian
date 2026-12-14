# ADR 0022: Status bar popups

**Status:** Accepted (2026-12-13). Adds to the status bar of
[ADR 0013](0013-status-bar-sync-and-blame-line.md) and
[ADR 0016](0016-tofu-tab-and-quiet-status-bar.md).

## Context

The status bar's indentation, encoding and line-ending items were SwiftUI
`Menu`s, which macOS draws as system menus. They dropped down over the
status bar and past the window's edge, with the system's large corner
radius, and none of that can be changed on a system menu. More popups
from status bar items are planned, so they need one look.

## Decision

- **One popup for the status bar.** `StatusMenuPopup` in
  `Shell/StatusMenu.swift` is a borderless child panel of the project
  window. Items open it through `StatusMenuButton`, with the rows given as
  `StatusMenuSection`s of `StatusMenuItem`s. Status bar items don't use
  `Menu`, `NSMenu` or `.popover`.
- **Placement.** Its bottom edge is 4 pt above the status bar. It lines up
  under the item that opened it but stays at least 6 pt inside the
  window's sides, and no taller than the window above the bar.
- **Look.** It has 6 pt corners, the pane background (`PaneStyle.background`),
  a 1 pt `PaneStyle.separator` border, the window shadow and 4 pt
  padding. Text uses the status bar's font (`PaneStyle.chromeFont` at
  `StatusBar.fontSize`). Section headings are in the secondary colour, and
  a `PaneStyle.divider` hairline separates sections. Rows are 22 pt high
  with a checkmark column. The row under the pointer or chosen with the
  arrow keys gets a 3 pt rounded selection wash.
- **Behaviour.** It works like a menu. Up, Down and Return choose a row.
  It closes after a choice, on a click outside it, on a second click on
  its item, on Escape, and when the window resigns key, resizes or
  closes.
- **Later popups** reuse it. Content that isn't a list of choices extends
  `StatusMenuPopup` to host other SwiftUI views in the same frame,
  placement and chrome, rather than adding a second kind of popup.

## Consequences

The status bar's popups match the window's flat style and stay inside it.
In exchange, the app owns menu behaviour that AppKit gave for free: no
type-to-select, and keys reach the popup through a local event monitor
while the project window is key.
