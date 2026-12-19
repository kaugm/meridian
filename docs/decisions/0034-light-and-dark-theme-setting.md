# ADR 0034: A Light or Dark theme setting, with Ayu Dark from dempfi/ayu

**Status:** Accepted (2026-12-16). Changes the appearance row in
REQUIREMENTS (Meridian no longer follows the system's light or dark
mode) and the source of the dark colours in
[ADR 0009](0009-ayu-theme-and-folder-icons.md).

## Context

Meridian followed the system's appearance: Ayu Light in light mode, Ayu
Dark in dark mode. The user asked for a setting to choose between a
light and a dark theme, light being the scheme they use today, with the
dark colours taken from Ayu Dark in
[dempfi/ayu](https://github.com/dempfi/ayu) (the Sublime Text ayu, MIT,
same author as vscode-ayu).

## Decision

- **Settings › General › Theme**: Light or Dark, a segmented picker over
  `AppSettings.theme` (UserDefaults key `Appearance.Theme`, values
  `light` and `dark`). Light is the default, so nothing changes until the
  user picks Dark. There is no "follow the system" choice.
- **One switch for the whole app.** `AppModel` sets `NSApp.appearance` to
  Aqua or Dark Aqua and re-applies it when the setting changes. Every
  colour in `Ayu` and `PaneStyle` is already a dynamic colour resolved
  against the appearance, so windows, popups, the editor, syntax colours
  and the terminal (which re-applies its colours when its appearance
  changes) all switch at once with no relaunch. System controls and
  Settings follow too. The terminal's margin is drawn in `updateLayer`
  so it no longer keeps the colour it had when first shown.
- **Dark values from dempfi/ayu.** `Ayu`'s dark column is checked against
  `ayu-dark.sublime-color-scheme` and `ayu-dark.sublime-theme`. Most
  values were already the same as vscode-ayu's; these changed:
  text `#bfbdb6` (`foreground`), line numbers `#5a6378a6`
  (`gutter_foreground`) and the current one `#5a6378` (the theme's label
  colour), selected rows `#47526633` (selected `tree_row`), added lines
  `#70bf56` (`line_diff_added`), and numbers and language constants
  `#e6b450` (`constant.numeric`, `constant.language`; vscode-ayu has
  them purple). Sublime has no terminal, so the dark ANSI colours stay
  vscode-ayu's. The light column is unchanged.

- **Darker background** (2026-12-18, at the user's request). In dark mode
  the window's background is `#0a0d12`, the current line `#12161e` and the
  borders `#181c25`, in place of ayu's `#10141c`, `#161a24` and `#1b1f29`.

## Consequences

- A user who ran Meridian in dark mode now gets the Light theme until
  they pick Dark in Settings.
- Adding "Mirage", or a "System" choice, is one more `Theme` case and,
  for Mirage, another column in `Ayu`.
