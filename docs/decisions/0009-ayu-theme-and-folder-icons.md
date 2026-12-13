# ADR 0009: The ayu colour scheme and outline folder icons

**Status:** Accepted (2026-12-13). Supersedes the colours and the folder
icons in [ADR 0008](0008-theme-and-file-icons.md).

## Context

The user asked for the colour scheme and syntax highlighting of ayu
([ayu-theme/vscode-ayu](https://github.com/ayu-theme/vscode-ayu), MIT),
with the colours taken from that repository, and for plain folder icons
like the ones in Claude Code's file pane in place of the Material Icon
Theme's coloured folders.

## Decision

- **One palette, `Ayu`.** Every colour is copied from the theme's
  `ayu-light.json` and `ayu-dark.json` and named after its VS Code key:
  Ayu Light in light mode, Ayu Dark in dark mode. `PaneStyle`,
  `SyntaxTheme` and `TerminalProfile` read from it, so chrome, code and
  terminal are one scheme.
- **Window and editor**: the one flat background is ayu's
  `editor.background` (ADR 0006 stays: the theme's slightly different
  sidebar, panel and status bar backgrounds are not used). Text is
  `editor.foreground`, the caret and accent ayu's orange-gold
  (`editorCursor.foreground`), selected text `editor.selectionBackground`,
  the current line `editor.lineHighlightBackground`, line numbers
  `editorLineNumber.*`, hairlines `panel.border`. Selected tabs and tree
  rows use ayu's neutral `list.activeSelectionBackground` wash rather than
  a tint of the accent.
- **Syntax**: each `SyntaxRole` takes the colour ayu gives the matching
  TextMate scope: keywords orange, strings green, numbers and constants
  purple, keys (`entity.name.tag`) cyan, types and labels
  (`entity.name`) blue, functions yellow, interpolations
  (`variable.member`) red, escapes teal, comments grey. Ayu's italics and
  bold are not applied; the editor colours text only.
- **Terminal**: ayu's 16 ANSI colours, its text colour and its cursor
  colour, on the window's background. The cursor's shape and blink still
  come from Terminal.app's default profile.
- **Folders** are plain outline folders, closed and open, drawn in code
  (`FileIcon`) as template images in the tree's secondary text colour,
  with a 1.25-point stroke to sit with SF Symbols. File type icons stay
  the Material Icon Theme's; its `folder*.svg` files are removed.

## Consequences

- Ayu's light palette is low-contrast by design (text is
  `#020a12a3`, comments `#adaeb1` on `#fcfcfc`); the WCAG 4.5:1 guarantee
  that ADR 0008's Primer palette gave is gone, by choice.
- A later "Mirage" option would be one more column of values in `Ayu`.
- The terminal no longer follows the user's Terminal.app colours.
