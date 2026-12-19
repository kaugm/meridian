# ADR 0044: Drop fixed colours from the zsh prompt

**Status:** Accepted (2026-12-18). Refines "The user's prompt" in
[ADR 0039](0039-view-menu-and-always-on-terminal.md).

## Context

A prompt can name colours by number (`%F{22}`, a very dark green) or hex.
Those ignore the theme, so a prompt made for a light terminal is close to
unreadable on the dark background. The user didn't want to change their
`.zshrc`.

## Decision

Before each prompt, the zsh integration replaces `%F{16}` to `%F{255}` and
`%F{#...}` in `PROMPT` and `RPROMPT` with `%f`, the terminal's text colour.
Named colours and 0 to 15 come from Meridian's palette and stay, so a red
prompt after a failed command still shows. A prompt that sets backgrounds
(`%K`) is left alone. Nothing is written to the user's files.

## Consequences

Colours written as raw escape sequences, and bash and fish prompts, are not
changed. Other terminals show the prompt as before.
