# ADR 0010: Invisible pane divider, 0.987 background, monospaced chrome

**Status:** Accepted (2026-12-13). Amends the separators in
[ADR 0006](0006-flat-pane-layout.md) and
[ADR 0007](0007-single-side-pane.md) and the background in
[ADR 0009](0009-ayu-theme-and-folder-icons.md).

## Context

After living with the ayu layout, the user asked for a few refinements:
more room between the traffic lights and the first tab, no vertical line
between the editor and the side pane, a light background of exactly 0.987
on each of R, G and B, and a default font that is "a bit more monospaced,
so this looks more techy, but not too much". They also asked for the open
tabs to come back on relaunch; that is an ARCHITECTURE §3 item
(`ProjectState`) and needs no decision.

## Decision

- **No line between editor and side pane.** `PaneSeparator` draws
  nothing; its one-point column and the grab area either side of it stay,
  with the resize pointer, so the pane still resizes by dragging. The
  hairline above the status bar stays.
- **Background.** In light mode every pane sits on sRGB (0.987, 0.987,
  0.987) instead of ayu's `#FCFCFC` (0.988), set in
  `PaneStyle.backgroundColor` because `Ayu.Swatch` holds 8-bit values that
  can't express it. Dark mode keeps Ayu Dark's `editor.background`.
- **Monospaced chrome, not everything.** Names and figures in the chrome
  (editor and terminal tabs, file tree rows, the status bar) use SF Mono
  through `PaneStyle.chromeFont`, about a point smaller than the system
  font they replace. Pane titles, banners, dialogs, Settings and the
  welcome window keep SF Pro, so the window reads as technical without
  being a wall of monospace.
- **A roomier status bar.** 28 points tall (was 24) with 11-point text
  (was 10), so it reads at a glance.
- **Tab inset.** The title bar leaves 92 points for the traffic lights
  (was 78).

## Consequences

- Changing the chrome font later is one function in `PaneStyle`.
- Without a visible line, the divider is found by the resize pointer
  alone.
