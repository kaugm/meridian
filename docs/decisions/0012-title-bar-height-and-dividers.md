# ADR 0012: A taller title bar and faint dividers

**Status:** Accepted (2026-12-13). Amends the separators in
[ADR 0007](0007-single-side-pane.md) and
[ADR 0010](0010-ui-refinements.md).

## Context

With the terminal's tab row gone (ADR 0011), the user asked for a little
more room around the title bar's tabs, with the tabs kept the same size,
and for the separators back between the title bar, the editor and the
side pane: very light, sRGB 0.93 on each channel.

The same change fixed the pane title row's buttons (the terminal switcher,
New Terminal, the file filter's magnifying glass), which did nothing when
clicked: the row's window-drag area (`WindowDragGesture`) lay under the
whole row, buttons included, and took their clicks. The editor's tabs
escaped it because they sit in a scroll view of their own.

## Decision

- **Title bar height.** `TitleBar.height` is the system title bar's height
  (at least 32 points) plus `TitleBar.extraHeight`, 6 points; the side
  pane's title row uses the same height. Tabs stay 22 points high.
- **Traffic lights.** AppKit centres the close, minimize and zoom buttons
  in its own, shorter title bar. `TrafficLights` moves them down to the
  middle of the taller one, and again whenever AppKit puts them back (it
  watches the buttons' frames). The shift is a few points, which keeps them
  inside AppKit's title bar view, so they still take clicks.
- **Dividers.** A one-point line in `PaneStyle.divider` runs under the
  title bar (under the editor's tabs and under the pane's title row) and
  between the editor and the side pane, where `PaneSeparator` draws it and
  still takes drags either side of it. In light mode it is sRGB (0.93,
  0.93, 0.93); in dark mode ayu's `panel.border`. The hairline above the
  status bar keeps `PaneStyle.separator`.
- **Drag areas.** In the pane's title row, only the empty space between
  the title and the action drags the window.

## Consequences

- Moving the traffic lights relies on AppKit's private title bar layout
  staying as it is; if a macOS update moves them differently, they may sit
  a few points off centre, but they keep working.
- More than a few points of extra height would push the buttons outside
  AppKit's title bar view, where clicks no longer reach them.
