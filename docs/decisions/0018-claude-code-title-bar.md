# ADR 0018: A title bar measured from Claude Code's

**Status:** Accepted (2026-12-13). Replaces the toolbar title bar of
[ADR 0017](0017-scrolling-blame-and-no-aws-pane.md) and the heights in
[ADR 0016](0016-tofu-tab-and-quiet-status-bar.md).

## Context

ADR 0017 gave each window an empty unified toolbar so AppKit would centre
the traffic lights itself. AppKit's title bar became 52 points, but the
drawn title bar, sized from the safe area, came out 66 points, so the
tabs and icons sat 7 points below the traffic lights. The user asked for
the title bar's height and padding to match Claude Code's, with every
icon, tab and window button on one line.

## Decision

Measured from a 2x capture of Claude Code's window:

| | Claude Code | Meridian |
|---|---|---|
| Title bar height (line under it at) | 44 pt | `TitleBar.height` 44 |
| Centre line of buttons and controls | 22 pt down | 22 pt |
| Close button's left edge | 17 pt | `TrafficLights` `leadingInset` 17 |
| Button pitch | 23 pt (AppKit's) | 23 |
| First control after the zoom button | ~12 pt | tabs start at 88 pt |
| Hover washes, segmented control | 28 pt | `itemHeight` 28 |
| Icons | ~16 pt | `iconSize` 16; panel glyph 14 by 12 plus stroke |
| Last control to right edge | 14 pt | `controlsPadding` 14 |

- **No toolbar.** `TrafficLights` does what Electron does for Claude Code
  (`WindowButtonsProxy`): it resizes AppKit's title bar container to 44
  points, pinned to the window's top, then centres the close, minimize and
  zoom buttons in it at 17, 40 and 63 points. Moving only the buttons
  fails on macOS 26 because the zoom button goes back to AppKit's layout;
  once the container is the full height, it stays. The placer redoes this
  when AppKit lays out the title bar again: when a button or the
  container changes frame, the window resizes, gains or loses key, or
  leaves full screen.
- **One fixed height.** The drawn title bar and the pane's title row are
  `TitleBar.height` in and out of full screen, no longer derived from the
  safe area.

## Consequences

- Measured after the change, the buttons and the pane button cover the
  same pixels as Claude Code's, and tab text, washes and icons are
  centred within half a point of the buttons. This holds after a resize
  and while the window is inactive.
- This relies on AppKit's private title bar view hierarchy (the buttons'
  superview's superview is the container), as ADR 0012's placement did.
  If a macOS update changes it, the buttons fall back to AppKit's
  position and nothing else breaks.
