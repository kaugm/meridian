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
  with shortcuts shown in the menus. The title bar's search field doubles
  as a **command palette** for the keyboard: a prefix picks commands,
  git, files, a line, the terminal, settings or OpenTofu
  ([ADR 0032](decisions/0032-command-palette.md)).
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
| Appearance | **A Light or Dark theme chosen in Settings › General** (Light by default), not the system's setting ([ADR 0034](decisions/0034-light-and-dark-theme-setting.md)). |
| Settings | Native **Settings window** (UserDefaults) plus an optional, committable per-project **`.meridian.toml`**. |

## Window layout

- **Editor** on the left, showing one file at a time.
- **One side pane** on the right, flush with the editor: the current
  mode (Files · Git · Tofu) at the top and the terminal under it, split by
  a draggable hairline; either can be hidden and the other fills the
  pane. The terminal is never at the bottom of the window
  ([ADR 0007](decisions/0007-single-side-pane.md),
  [ADR 0036](decisions/0036-flush-split-side-pane.md)).
- **Flat**: one background, not a translucent split view
  ([ADR 0006](decisions/0006-flat-pane-layout.md)). A faint line (sRGB
  0.93 grey in light mode) runs under the title bar and the pane's title
  row from edge to edge, with the focused tab's stretch in orange (blue in
  dark mode); a one-point line of the same colour between the editor and
  the pane drags to resize it; a hairline sits above the status bar
  ([ADR 0012](decisions/0012-title-bar-height-and-dividers.md),
  [ADR 0036](decisions/0036-flush-split-side-pane.md)).
- **Theme**: ayu's colours throughout (Ayu Light for the Light theme,
  Ayu Dark for the Dark theme): background, text, accent, selection,
  syntax and terminal, Light taken from ayu-theme/vscode-ayu, Dark from
  dempfi/ayu ([ADR 0034](decisions/0034-light-and-dark-theme-setting.md)). Plain outline folder icons in the tree and
  Material Icon Theme file type icons in the tabs; the tree shows no file
  type icons (ADR 0036)
  ([ADR 0008](decisions/0008-theme-and-file-icons.md),
  [ADR 0009](decisions/0009-ayu-theme-and-folder-icons.md)).
- **Title bar**: the editor's tabs over the editor, then the ‹
  command palette button at its right end, and the side pane's switcher over the pane,
  aligned left. Each tab is the file's type icon and name;
  the selected one sits on a light wash of the accent, the others have
  none. The title bar matches Claude Code's: 44 points high, with the
  traffic lights, the 28-point tabs (12.5-point names) and the 18-point (ADR 0019)
  icon buttons all centred 22 points down, the close button 17 points
  from the left edge and 14 points after the last control
  ([ADR 0018](decisions/0018-claude-code-title-bar.md)).
- **Pane switcher**: the pane's title row, 44 points high like the title
  bar, shows `files`, then `git` while the Git pane shows, then, in
  projects with OpenTofu configuration, `tofu` (with the viewed workspace
  in orange while `TF_WORKSPACE` is set), in lowercase SF Mono; the one
  showing is underlined like the focused editor tab
  ([ADR 0036](decisions/0036-flush-split-side-pane.md)). The tree starts
  with a row for the opened folder, and the row under the pointer gets a
  light wash across the pane's full width. While the search field is open
  the editor's tabs show only their icons and the field fills the rest of
  the title bar (ADR 0019). At the far right only the panel button
  (Claude Code's "SidebarRight" glyph: a rounded window with a short bar
  inside near its right edge) hides the whole pane; it moves to the title
  bar's right end while the pane is hidden
  ([ADR 0015](decisions/0015-pane-switcher-search-and-tofu-item.md),
  [ADR 0016](decisions/0016-tofu-tab-and-quiet-status-bar.md),
  [ADR 0017](decisions/0017-scrolling-blame-and-no-aws-pane.md)).
- **Terminal**: no header, tab row or scroller; inset 16 points; with
  several tabs a muted "2/3 ▾" in its top right margin opens the tab menu
  ([ADR 0011](decisions/0011-terminal-tab-switcher.md), ADR 0036). An
  optional minimal `❯` prompt in the underline colour (Settings ›
  Terminal, on by default).
- **Status bar**: a thin bar along the bottom holds the status, laid out
  as VS Code's, with no mode icons: the Git branch opens its pane; the
  OpenTofu workspace and AWS profile only report (left: Git branch,
  ahead/behind "↑ 2 ↓ 0" with click-to-sync, error and warning counts;
  right: in OpenTofu projects the cube and workspace, the AWS profile or
  "default", then caret and format, all in one text size, the language
  name in Ayu's keyword orange;
  [ADR 0019](decisions/0019-tofu-status-item-compact-tabs-and-root-row.md);
  [ADR 0013](decisions/0013-status-bar-sync-and-blame-line.md),
  [ADR 0016](decisions/0016-tofu-tab-and-quiet-status-bar.md)). The
  file's path in the project and who last edited the caret's line sit
  above the editor's first line and scroll with the text
  ([ADR 0014](decisions/0014-editor-and-title-bar-refinements.md),
  [ADR 0017](decisions/0017-scrolling-blame-and-no-aws-pane.md)). Each
  feature's own actions live in its pane's context menu; the menu bar
  has no Git, Tofu or AWS menu.
- No inspector panel. Details show in the main area or in popovers.
- **Launch** reopens the most recently opened folder (after restoring any
  windows); the welcome window shows only when there is no folder to open.

## Files

- A lazy **sidebar tree** with git status badges, each file's size at the
  right of its row ([ADR 0020](decisions/0020-file-sizes-in-the-tree.md)),
  and a **Favorites** (bookmarks) section. **Search** is one ‹ button at the right
  end of the title bar that expands into the command palette
  ([ADR 0032](decisions/0032-command-palette.md)): with no prefix
  (Shift-Command-F) it lists matching lines in the tree's place, `/`
  (Command-P) filters the tree by name or path
  ([ADR 0015](decisions/0015-pane-switcher-search-and-tofu-item.md)),
  and in OpenTofu projects `%` with a resource lists resources from every
  root's state ([ADR 0028](decisions/0028-opentofu-workspaces-and-state.md)); `>`, `#`, `:`, `$`, `~`
  and `%` with a tofu command run things. In
  a file or text search a word like `.tf` or `*.tfvars` narrows to that file type
  ([ADR 0023](decisions/0023-file-type-search.md)). Command-F opens the
  field; in Text a replace row (Option-Command-F) drops down under it,
  over the editor, and replaces the matches across the project
  ([ADR 0027](decisions/0027-search-and-replace.md)). Dotfiles
  always show. File operations are keyboard shortcuts (⌘N, ⇧⌘N, ⌘R,
  ⌘⌫) and context-menu items. The only button is a menu icon (two
  left-aligned lines, the lower shorter) at the right of the project root row, always shown, whose menu holds New
  File, New Folder, Refresh, Collapse All and Reveal in Finder.
- Single-click previews a file (a preview tab, replaced on the next
  single-click). Double-click opens it as a permanent tab.
- Previews for Markdown (rendered), JSON, YAML, HCL, plain text and other
  config files.

## Editor

- A **full editor** built on our **own TextKit 2 wrapper** (NSTextView),
  with **standard Mac keys**. No Vim mode.
- **Tree-sitter** highlighting, folding and breadcrumbs. Find is the
  title bar's search and replace (Command-F,
  [ADR 0027](decisions/0027-search-and-replace.md)); Find Next/Previous
  step through the open file with NSTextFinder. Go to line, comment
  toggle, auto-indent.
- YAML/JSON depth as in the brief: validation with line/column, format,
  minify (JSON), re-indent (YAML), fold, structural navigation, and search
  by key/value. They live in a Format menu and the editor's context menu,
  not a toolbar strip; problems open from the status bar's counts; JSON
  from 8 MB opens in an inspector
  ([ADR 0026](decisions/0026-yaml-json-tools.md)).
- Highlighting also covers Python, JavaScript and Swift. Installed
  linters (ruff, ESLint, yamllint, SwiftLint, TFLint) check open files
  and their problems are underlined like any other; a missing linter is
  skipped, and each can be turned off in Settings › Tools. Language
  servers (type errors, completion) are not planned yet
  ([ADR 0031](decisions/0031-more-languages-and-external-linters.md)).

## Git

| Topic | Decision |
|---|---|
| Staging | **File-level first.** Hunk staging comes in a later phase. Line-level staging is not planned. |
| Diff view | **Inline first**, with syntax highlighting and word-level changes. Side-by-side comes later. |
| Status bar | The branch and sync items open popups with more data and actions: switch and create branches, sync, pull, push, fetch ([ADR 0024](decisions/0024-git-service-and-status-bar-git-popups.md)). |
| History and branches | Changes, History and Branches views in the Git pane; commit detail in the editor area; fetch, pull and push run in the background with progress and Retry in Terminal for credentials; pull is fast-forward only unless Settings says rebase ([ADR 0025](decisions/0025-git-history-branches-and-streamed-remotes.md)). |
| Everything else | As in the brief: status, commit, history, branches, fetch/pull/push, incoming/outgoing, confirmed discards. |

## AWS (carried over)

- The profile applies **only to processes Meridian starts**: its own
  commands *and* new sessions in the embedded terminal. It never touches the
  user's other shells or `~/.aws`.
- **Remembered per project** and visible in the OpenTofu pane, beside the workspace, with a menu of the profiles in
  `~/.aws` to switch to
  ([ADR 0030](decisions/0030-aws-profile-switcher-in-the-opentofu-pane.md)).
  There is no AWS pane or AWS menu
  ([ADR 0017](decisions/0017-scrolling-blame-and-no-aws-pane.md)); the
  account ID, SSO expiry and re-login are for a later phase.
- **No menu bar extra.** Meridian puts no icon in the menu bar;
  notifications warn before expiry.
- Secrets are never read into the app's own values, displayed or logged.

## OpenTofu (carried over)

- **`tofu` only.** No Terraform fallback.
- **Plan, never apply.** Workspaces, state inspection, validate, fmt, plan,
  and a structured plan view.
- **Several roots per project**, each with its own viewed workspace
  (`TF_WORKSPACE` for Meridian's commands only); switching the folder's
  workspace and `tofu init` always ask first. Sensitive values are masked
  until revealed one by one
  ([ADR 0028](decisions/0028-opentofu-workspaces-and-state.md)).
- **Validate, fmt and plan** live in the OpenTofu pane's context menu (no
  Tofu menu); validate's problems join the editor's, fmt is previewed as a
  diff before it runs, and a plan opens in a structured view in the
  editor area. Meridian refuses to run `tofu apply` or `destroy` at all;
  its hand-off is a copied command for a saved plan
  ([ADR 0029](decisions/0029-opentofu-validate-fmt-plan.md)).

## Notifications

macOS notifications fire when a long-running operation finishes while
Meridian is in the background (tofu plan, push/pull/fetch), and when an SSO
session is about to expire or has expired.

## Scale targets (carried over)

Meridian must stay responsive with **10k+ file monorepos with long history**
and **tofu states with thousands of resources and nested modules**.
