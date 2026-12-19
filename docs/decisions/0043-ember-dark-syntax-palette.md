# ADR 0043: Ember, a muted syntax palette for dark mode

**Status:** Accepted (2026-12-18). Replaces Ayu Dark's syntax colours from
[ADR 0034](0034-light-and-dark-theme-setting.md); the light theme is
unchanged.

## Context

The dark background is now darker than ayu's, and Ayu Dark's saturated
syntax colours clashed with it. The user chose Ember from four palettes
shown on the new background.

## Decision

`SyntaxTheme` pairs Ayu Light's token colours with these dark values:

| Role | Dark |
| --- | --- |
| Keyword, heading | `#d99a6c` |
| String | `#a9b67c` |
| Number, constant | `#d6b877` |
| Property | `#c9bfae` |
| Type, link | `#8fb0b5` |
| Function, label | `#ddbb8a` |
| Variable, literal | `#c98f80` |
| Escape | `#9db8a0` |
| Comment | `#7a7168` |

The editor, diffs and the JSON inspector read them from `SyntaxTheme`.

## Consequences

Window chrome and the terminal keep ayu's dark colours, so the status
bar's language name stays orange. The focused tab's underline now uses that
orange in dark mode too, replacing the blue of
[ADR 0035](0035-floating-pane-card-and-underlined-tabs.md).
