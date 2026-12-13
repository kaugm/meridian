# ADR 0008: A white theme with one calm accent, Primer syntax colours and file type icons

**Status:** Accepted (2026-12-13). Supersedes the colour choice in ADR 0003,
the indent guides in ADR 0006 and the tab look in ADR 0007. Its colours
and folder icons are superseded by
[ADR 0009](0009-ayu-theme-and-folder-icons.md) (ayu, outline folders).

## Context

The user found the window too dull: neutral greys everywhere, the
system's blue for selections, syntax colours borrowed from the terminal's
ANSI palette, SF Symbols for every file. They asked for a background
closer to white, a calming accent, a minimal light syntax theme, real file
type icons, and no indent guide lines in the tree, while keeping the look
modern, clean and minimal.

## Decision

- **Colours live in `PaneStyle`.** One flat background, white in light
  mode (a soft charcoal in dark), lighter hairlines than the system
  separator, and one accent: a muted teal. The accent marks only what is
  selected or active: a light wash behind the selected editor tab,
  terminal tab and tree row (text on it keeps its normal colour), the
  active status bar icon, the caret, text selection, the current-line
  band (very faint) and filter matches. SwiftUI views get it as `.tint`.
  Every colour is dynamic, with its own dark-mode value.
- **Syntax colours are GitHub's Primer palette**: "Light Default" in
  light mode, "Dark Default" in dark (`SyntaxTheme`). Keywords red,
  strings navy, numbers and constants blue, keys green, types and
  variables orange, functions purple, comments grey; punctuation and plain
  words stay in the text colour. Each passes 4.5:1 on its background, so
  the contrast adjustment the ANSI palette needed is gone. The terminal
  keeps the Terminal.app profile's colours.
- **File type icons from the Material Icon Theme** (MIT; SVGs and licence
  in `Resources/FileIcons`, copied into the bundle by `build-app.sh`).
  `FileIcon` picks one by exact file name, then extension, and caches the
  images; they show in the Files tree, Favorites and the editor's tabs.
  macOS draws SVG in `NSImage`, so no dependency is added. A run outside
  the bundle falls back to SF Symbols.
- **No indent guides.** Tree depth shows by indentation alone.
- **The side pane's title is aligned left** and centred vertically in its
  part of the title bar; its one action (filter, New Terminal) stays at
  the far right.

## Consequences

- The tree draws its own selection (`FileRowView`), so rows never use the
  system's emphasized style and their text stays dark on the wash.
- New file types need an entry in `FileIcon` and, if the theme has no icon
  bundled for them yet, its SVG copied into `Resources/FileIcons`.
