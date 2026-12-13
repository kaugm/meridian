# Phase 05: Embedded terminal

**Goal:** a bottom terminal panel with tabs, running the user's shell in
the project with the window's execution context.

**Depends on:** 01 (it can run any time after 01)

## Scope

**In:** the SwiftTerm terminal view ported from vtx, shell launch with
integration (OSC 7), terminal tabs, Terminal.app colors, the "Open in
Terminal Here" action, an API to run an interactive command in a new tab
(used by AWS SSO, git auth and tofu init), and the stale-context banner.

**Out:** splits inside the panel (vtx does panes), command history
features.

## Tasks

- [x] Port `TerminalPane` → `TerminalSessionView` (representable around
      `LocalProcessTerminalView`), dropping the vtx `Pane`/split-tree base.
- [x] Port `ShellIntegration` → `MeridianCore/ShellLaunch`: login shell,
      zsh/bash/fish bootstrap without touching dotfiles, OSC 7 working
      directory, `TERM_PROGRAM=Meridian`, env from `ExecutionContext`.
      Drop the vtx-only OSC 6973 features.
- [x] Port `TerminalProfile` for colors; follow light/dark; font from
      Settings › Terminal.
- [x] `TerminalStore`: tabs (new Cmd-T when the panel is focused, close,
      rename), titles from the working directory or running command, a
      shell tab that closes when its shell exits (an exit status if it
      failed before its first prompt), the pane hidden when its last tab
      closes, and processes terminated on window close (with a
      confirmation if something is running).
- [x] `TerminalStore.runInteractive(command:context:) async -> Int32`:
      opens a tab, runs the command, reports its exit status, and keeps
      the tab open.
- [x] Files context menu "Open in Terminal Here" (from 02) now works.
- [x] Stale banner: when the window's `ExecutionContext` changes, existing
      tabs show "Started with <old profile>. New terminal with <new>".
- [x] Focus handling: Ctrl-` toggles the panel and focuses the terminal;
      Esc does *not* leave the terminal (programs need it).

## Acceptance criteria

- [ ] zsh, bash and fish start with the user's own config and correct PATH;
      `cd` updates the tab title.
- [ ] vim, less, htop and tofu output render correctly; mouse reporting
      works in apps that request it.
- [x] `runInteractive("aws --version")` shows output and returns status 0.
- [x] Closing a window with a running process asks first.

## Notes

- `runInteractive` takes the command as an argument array
  (`runInteractive(["aws", "--version"])`) and quotes it, so callers can't
  inject shell syntax through a profile or path name.
- The tab model is `TerminalSession`, which owns `TerminalSessionView` (the
  `LocalProcessTerminalView` subclass); `TerminalPanel` hosts the selected
  one.
- After this phase the terminal moved from the bottom panel to a pane on
  the right of the editor ([ADR 0006](../decisions/0006-flat-pane-layout.md)).
- Command-K is View › Clear Terminal: SwiftTerm doesn't let a subclass
  override `performKeyEquivalent`.
- `Meridian --benchmark-terminal out.json` checks each installed shell (prompt,
  `cd` → title, environment), the foreground program, vim's alternate
  screen, mouse reporting, `runInteractive`, the stale profile and the close
  guard. fish was not installed on the development Mac, so it is covered by
  unit tests of its launch only.

## Kickoff prompt

```
We're starting Phase 05 of Meridian. Read CLAUDE.md,
docs/ARCHITECTURE.md (§4 Terminal, §8),
docs/decisions/0004-scoped-context.md and docs/phases/05-terminal.md. Port
TerminalPane.swift, ShellIntegration.swift and TerminalProfile.swift from
~/dev/vtx_terminal/Sources/VTX, keeping vtx's rule that the user's dotfiles
load unchanged. Propose a short plan, then implement. Tick boxes in the phase
file, test zsh, bash and fish, and give me a manual test checklist. Don't
commit until I ask.
```
