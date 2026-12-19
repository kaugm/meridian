# ADR 0045: The tabs move under an empty title bar, and a taller status bar

**Status:** Accepted (2026-12-19). Moves the tabs out of the title bar,
where [ADR 0007](0007-single-side-pane.md) and
[ADR 0037](0037-full-width-tab-bar.md) had them, and extends the edge
controls of [ADR 0042](0042-inset-lines-and-status-bar-pane-icon.md).

## Context

The user wanted the title bar empty, with the tabs and the + for New File
below it, a taller status bar, the line numbers indented, and the git dots in the file
tree lined up with the window's inset lines like the other controls at its
edges.

## Decision

- **Title bar.** It holds only the traffic lights, which stay centred 22
  points down (ADR 0018), and is 38 points high (44 at first), so the
  tabs sit closer to them. It drags the window and takes the double-click. In full
  screen, where the traffic lights aren't shown, it takes no space.
- **Tab bar.** The tabs and the + are in a 44-point row of their own
  (`TabBar`) under it, across the whole window. The line that was under
  the title bar is under this row, so the focused tab's underline is still
  a stretch of it. With no traffic lights to clear, the first tab starts
  where that line does, 2.5% of the window's width in.
- **Tree dots.** The dot of a folder with changes ends 2.5% of the window's
  width in from the window's edge, like the Explorer's menu icon above it.
  The status letters are centred in the dots' column, and file sizes move
  in with it.
- **Line numbers.** The editor's git change bars start at the same inset
  and the widest line number 8 points further in
  (`LineNumberGutter.leadingInset`). The column is at least two digits
  wide (was three), so short files don't look indented further. The
  current-line band still starts at the window's edge.
- **Inset.** The lines are 95% of the window's width (were 94%): the
  padding at the sides read as slightly too big.
- **Status bar.** 36 points high (was 28; 42 was too big), its items centred on one line.
  Their text and icons keep their sizes, which the popups share.

## Consequences

The editor and the side pane are 46 points shorter in a window, 8 in
full screen.
