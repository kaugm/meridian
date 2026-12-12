# Phase 01: Window shell and Exec

**Goal:** the real window structure and the plumbing every feature uses:
sidebar modes, toolbar, bottom panel slot, menus, Settings, per-project
state, and the `Exec` subprocess layer.

**Depends on:** 00

## Scope

**In:** `ProjectModel`, `NavigationSplitView` with Files / Git / Tofu / AWS
modes (placeholders), editor area placeholder, a collapsible bottom panel,
toolbar items (stubs), `MeridianCommands` (menus), the Settings window,
`.meridian.toml`, `ProjectState` persistence, `Exec` with
`ExecutionContext`, login-shell PATH capture, and a tool-missing empty
state.

**Out:** any feature logic.

## Tasks

- [ ] `ProjectModel` (`@MainActor @Observable`) created per window; holds
      stores (empty) and the `ExecutionContext`.
- [ ] Layout: sidebar mode switcher (segmented icons + Cmd-1…4 in the View
      menu), detail area, bottom panel toggle (Cmd-J), sizes persisted per
      project.
- [ ] `MeridianCommands`: one definition per action (title, shortcut,
      enabled-when) used by menus, context menus and buttons. Menus:
      File, Edit, View, Go, Git, Tofu, AWS, Window, Help (stubs disabled
      where not implemented).
- [ ] Settings window (tabs: General, Editor, Terminal, Tools) backed by
      an `@Observable` `Settings` model with UserDefaults write-through
      (the pattern of vtx's `Config`).
- [ ] `.meridian.toml` loader (TOMLDecoder): schema v1 (`[aws] profile`,
      `[tofu] roots`, `[files] exclude`). Parse errors show a non-modal
      banner with line number.
- [ ] `ProjectState` JSON in Application Support, keyed by canonical path
      hash; saved on change (debounced) and on window close.
- [ ] `Exec` actor: `run`, `stream`, cancellation, timeout, stderr
      capture, tool resolution with login-shell PATH, `ExecutionContext`
      env construction per ADR 0004, `os_signpost` intervals.
- [ ] Error presentation: a reusable `CommandFailure` view (summary +
      expandable stderr + Copy).
- [ ] Unit tests: env construction (profile set, credential vars
      stripped, TF_WORKSPACE), TOML schema, PATH merge.

## Acceptance criteria

- [ ] Switching sidebar modes by click and Cmd-1…4 works; the bottom panel
      toggles and keeps its height across relaunch.
- [ ] Every menu item shows its shortcut; disabled items explain nothing
      silently. They are simply disabled until their phase.
- [ ] Settings changes apply live and persist.
- [ ] A malformed `.meridian.toml` shows a banner with the line, and the
      app still works.
- [ ] A debug action running `git --version` through `Exec` works when the
      app is launched from Finder (proves PATH capture).

## Kickoff prompt

```
We're starting Phase 01 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md,
docs/ARCHITECTURE.md (§1–3), docs/decisions/0004-scoped-context.md and
docs/phases/01-window-shell.md. Reference ~/dev/vtx_terminal's Config.swift,
SettingsView.swift and CommandMenu.swift for patterns. Propose a short plan,
then implement. Tick boxes in the phase file, keep swift build warning-free,
add the listed tests, and give me a manual test checklist. Don't commit
until I ask.
```
