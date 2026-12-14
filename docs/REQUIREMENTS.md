# Meridian: Settled Requirements

`ops-devops-workspace-prompt.md` is the original product brief, written for a
terminal (TUI) app called *Ops*. The project has since changed direction.
This file records the decisions from the kickoff Q&A (2026-12-12), and where
it disagrees with the brief, **this file wins**.

## Identity

| | |
|---|---|
| Name | **Meridian** |
| CLI command | **`mrd`**: `mrd`, `mrd .`, `mrd ~/projects/infra` |
| Bundle id | `dev.meridian.app` |
| Per-project config | `.meridian.toml` |
| App data | `~/Library/Application Support/Meridian/` |

## What changed from the brief

- Meridian is a **native macOS app built with SwiftUI** (AppKit where SwiftUI
  falls short), not a terminal app. The brief's TUI-specific requirements
  (rendering into a terminal pane, SGR mouse, kitty keyboard, `hjkl`
  everywhere) no longer apply. Mouse and keyboard support are native.
- It **includes an embedded terminal panel**, which the brief listed as a
  non-goal. Pane multiplexing stays a non-goal: vtx does that.
- Discoverability comes from **native menus, toolbars and context menus**,
  with shortcuts shown in the menus. There is **no command palette and no
  Quick Open**.
- The three-column ranger-style file browser is replaced by a **sidebar file
  tree with preview**.

## Platform and build

| Topic | Decision |
|---|---|
| Language / UI | Swift 6 (strict concurrency), SwiftUI + Observation; AppKit through representables for the editor, terminal and any list that measures too slow. |
| OS | **macOS 26+** only. |
| Build | **SwiftPM + `build-app.sh`** in the vtx style: no Xcode project, ad-hoc signed, personal use. Not sandboxed, because Meridian runs git, tofu and aws as subprocesses. |
| Launching | `Meridian.app`, plus the **`mrd` CLI launcher** that opens a folder in a window (like `code .`). |
| Windows | **One window per project folder.** Several projects means several windows. |
| Appearance | **Native, follows system light/dark.** The editor uses a built-in light/dark code theme. |
| Settings | Native **Settings window** (UserDefaults) plus an optional, committable per-project **`.meridian.toml`**. |

## Window layout

- **Editor** on the left, showing one file at a time.
- **One side pane** on the right: the current mode (Files · Git · Tofu ·
  AWS) or the terminal, whichever was chosen last, filling the pane's
  height. The terminal is never at the bottom of the window
  ([ADR 0007](decisions/0007-single-side-pane.md)).
- **Flat**: one background, not a translucent split view
  ([ADR 0006](decisions/0006-flat-pane-layout.md)). Faint lines (sRGB
  0.93 grey in light mode) run under the title bar and between the editor
  and side pane, where the divider drags; a hairline sits above the status
  bar ([ADR 0012](decisions/0012-title-bar-height-and-dividers.md)).
- **Theme**: ayu's colours throughout (Ayu Light, Ayu Dark in dark
  mode): background, text, accent, selection, syntax and terminal, taken
  from ayu-theme/vscode-ayu. Plain outline folder icons and Material Icon
  Theme file type icons in the tree and tabs
  ([ADR 0008](decisions/0008-theme-and-file-icons.md),
  [ADR 0009](decisions/0009-ayu-theme-and-folder-icons.md)).
- **Title bar**: the editor's tabs over the editor, and the side pane's
  title over the pane, aligned left. Each tab is the file's type icon and name;
  the selected one sits on a light wash of the accent, the others have
  none. The title bar is 6 points taller than the system's, with the
  traffic lights moved to its middle, so the 22-point tabs have room
  around them.
- **Pane titles**: in the title bar, the name in bold: Explorer, Source
  Control, OpenTofu, AWS. The Explorer's title has the file filter's
  magnifying glass at the far right. The terminal shows a tab switcher
  instead of a title (the current tab, styled like a selected editor tab,
  with a menu of all tabs) and New Terminal at the far right; it has no
  tab row of its own
  ([ADR 0011](decisions/0011-terminal-tab-switcher.md)).
- **Status bar**: a thin bar along the bottom holds the controls that
  switch the side pane (Files and Tofu mode icons and terminal toggle, all
  drawn the same size; the Git branch and AWS profile open their panes, so
  they have no icon) and the status, laid out as VS Code's (left: Git
  branch, ahead/behind "↑ 2 ↓ 0" with click-to-sync, error and warning
  counts; right: the file's path in the project, caret, format, AWS
  profile or "default";
  [ADR 0013](decisions/0013-status-bar-sync-and-blame-line.md)). Who last
  edited the caret's line sits above the editor's first line. Each feature's own actions live in its
  pane, whose context menu matches its menu-bar menu.
- No inspector panel. Details show in the main area or in popovers.
- **Launch** reopens the most recently opened folder (after restoring any
  windows); the welcome window shows only when there is no folder to open.

## Files

- A lazy **sidebar tree** with git status badges and a **Favorites**
  (bookmarks) section; the filter is a magnifying glass at the right of
  the Explorer's title row that expands into a field in that row. Dotfiles
  always show. The pane has no buttons: file operations are keyboard
  shortcuts (⌘N, ⇧⌘N, ⌘R, ⌘⌫) and context-menu items.
- Single-click previews a file (a preview tab, replaced on the next
  single-click). Double-click opens it as a permanent tab.
- Previews for Markdown (rendered), JSON, YAML, HCL, plain text and other
  config files.

## Editor

- A **full editor** built on our **own TextKit 2 wrapper** (NSTextView),
  with **standard Mac keys**. No Vim mode.
- **Tree-sitter** highlighting, folding and breadcrumbs. Native find bar
  (NSTextFinder), go to line, comment toggle, auto-indent.
- YAML/JSON depth as in the brief: validation with line/column, format,
  minify (JSON), re-indent (YAML), fold, structural navigation, and search
  by key/value.

## Git

| Topic | Decision |
|---|---|
| Staging | **File-level first.** Hunk staging comes in a later phase. Line-level staging is not planned. |
| Diff view | **Inline first**, with syntax highlighting and word-level changes. Side-by-side comes later. |
| Everything else | As in the brief: status, commit, history, branches, fetch/pull/push, incoming/outgoing, confirmed discards. |

## AWS (carried over)

- The profile applies **only to processes Meridian starts**: its own
  commands *and* new sessions in the embedded terminal. It never touches the
  user's other shells or `~/.aws`.
- **Remembered per project** and always visible: profile, account ID and
  SSO/credential expiry, in the AWS pane.
- **No menu bar extra.** Meridian puts no icon in the menu bar; the AWS
  pane shows the profile and expiry, with one-click re-login, and
  notifications warn before expiry.
- Secrets are never read into the app's own values, displayed or logged.

## OpenTofu (carried over)

- **`tofu` only.** No Terraform fallback.
- **Plan, never apply.** Workspaces, state inspection, validate, fmt, plan,
  and a structured plan view.

## Notifications

macOS notifications fire when a long-running operation finishes while
Meridian is in the background (tofu plan, push/pull/fetch), and when an SSO
session is about to expire or has expired.

## Scale targets (carried over)

Meridian must stay responsive with **10k+ file monorepos with long history**
and **tofu states with thousands of resources and nested modules**.
