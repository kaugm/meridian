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

- **Sidebar** with modes: Files · Git · Tofu · AWS.
- **Editor area** with tabs.
- **Bottom panel** holding the embedded terminal.
- **Toolbar**: project, branch, AWS profile and tofu workspace, each with a
  clickable menu.
- No inspector panel. Details show in the main area or in popovers.

## Files

- A lazy **sidebar tree** with git status badges, a filter field, a
  hidden-files toggle and a **Favorites** (bookmarks) section.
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
  SSO/credential expiry, in the toolbar.
- **Menu bar extra** showing the active profile and SSO expiry, with
  one-click re-login.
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
