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
  with shortcuts shown in the menus, and from the **Power Menu**
  (Shift-Command-P): a popup in the middle of the window with one line to
  type on, whose prefix picks files, a view or line, commands, git,
  OpenTofu, the terminal or settings
  ([ADR 0041](decisions/0041-power-menu.md)).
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
  view (Explorer · Git · OpenTofu) at the top and the terminal under it,
  split by a draggable hairline. The terminal shows whenever the pane does
  and is never at the bottom of the window
  ([ADR 0007](decisions/0007-single-side-pane.md),
  [ADR 0036](decisions/0036-flush-split-side-pane.md),
  [ADR 0039](decisions/0039-view-menu-and-always-on-terminal.md)).
- **Flat**: one background, not a translucent split view ([ADR
  0006](decisions/0006-flat-pane-layout.md)). A faint line (sRGB 0.93
  grey in light mode) runs under the tab bar, with the focused tab's stretch in orange; a one-point line of the same colour between the
  editor and the pane drags to resize it; a hairline sits above the
  status bar. The lines under the tab bar and above the status bar take
  95% of the window's width, centred, and the status bar's items, the
  first tab, the tab bar's +, the pane titles' right-hand controls,
  the tree's git dots and the editor's git change bars keep to the same
  2.5% margins, with the line numbers just inside, and so do the views that
  fill the editor area (diff, commit, plan, resource, JSON inspector) ([ADR
  0042](decisions/0042-inset-lines-and-status-bar-pane-icon.md), [ADR
  0012](decisions/0012-title-bar-height-and-dividers.md), [ADR
  0036](decisions/0036-flush-split-side-pane.md)).
- **Theme**: ayu's colours throughout (Ayu Light for the Light theme,
  Ayu Dark for the Dark theme): background, text, accent, selection,
  syntax and terminal, Light taken from ayu-theme/vscode-ayu, Dark from
  dempfi/ayu, on a background darker than ayu's ([ADR 0034](decisions/0034-light-and-dark-theme-setting.md)).
  Code in the Dark theme uses Meridian's own muted, warm Ember palette
  instead of ayu's ([ADR 0043](decisions/0043-ember-dark-syntax-palette.md)). Plain outline folder icons in the tree and
  Material Icon Theme file type icons in the tabs; the tree shows no file
  type icons (ADR 0036)
  ([ADR 0008](decisions/0008-theme-and-file-icons.md),
  [ADR 0009](decisions/0009-ayu-theme-and-folder-icons.md)).
- **Title bar**: empty but for the traffic lights, 38 points high, and
  gone in full screen ([ADR
  0045](decisions/0045-tab-bar-under-an-empty-title-bar.md)).
- **Tab bar**: a row under the title bar with the editor's tabs across the whole window, then, at the very right, a + for New
  File; the editor and the side pane start under it ([ADR
  0037](decisions/0037-full-width-tab-bar.md)). Each tab is the file's
  type icon, name and close button, which is a coloured dot while the
  file has unsaved changes; the selected one is underlined. The
  row is 44 points high, with 28-point tabs (12.5-point names) and an
  18-point (ADR 0019) + centred in it. The traffic lights are placed as
  Claude Code's: centred 22 points down, the close button 17 points from
  the left edge
  ([ADR 0018](decisions/0018-claude-code-title-bar.md)).
- **View menu**: the pane's title row, under the tab bar and 44 points
  high like it, holds one label, the showing view's name in capitals with
  a caret (EXPLORER ▾, GIT ▾, OPENTOFU ▾); clicking it opens a menu of the
  three views right under it, the showing one checked, with the viewed
  workspace in orange beside it while `TF_WORKSPACE` is set
  ([ADR 0039](decisions/0039-view-menu-and-always-on-terminal.md)). There
  is no line under it. The tree lists the opened folder's contents with no
  row for the folder itself
  ([ADR 0040](decisions/0040-plain-text-panes.md)), and the row under the
  pointer gets a light wash.
- **Terminal**: a TERMINAL title in the style of the view's above it, no
  tab row or scroller; its text starts under the title, 24 points from the
  other edges; with several tabs a muted "2/3 ▾" at the title's right end
  opens the tab menu
  ([ADR 0011](decisions/0011-terminal-tab-switcher.md), ADR 0040).
  The prompt is the user's own `PS1` (ADR 0039), without its fixed text
  colours in zsh ([ADR 0044](decisions/0044-fixed-prompt-colours.md)).
- **Status bar**: a 36-point bar (ADR 0045) along the bottom holds the status, laid out
  as VS Code's, with no mode icons: the Git branch opens its pane; the
  OpenTofu workspace and AWS profile only report (left: Git branch,
  ahead/behind "↑ 2 ↓ 0" with click-to-sync, the focused file's error
  and warning counts ([ADR
  0038](decisions/0038-focused-file-problems-and-syntax-checks.md));
  right: in OpenTofu projects the cube and workspace, the AWS profile or
  "default", then caret as "24:12" and format, all in one text size, the language
  name in Ayu's keyword orange, and last a small icon, filled on the right
  while the side pane shows, that hides or shows the whole pane ([ADR
  0042](decisions/0042-inset-lines-and-status-bar-pane-icon.md)); [ADR
  0019](decisions/0019-tofu-status-item-compact-tabs-and-root-row.md);
  [ADR 0013](decisions/0013-status-bar-sync-and-blame-line.md), [ADR
  0016](decisions/0016-tofu-tab-and-quiet-status-bar.md)). The file's
  path in the project sits above the editor's first line and scrolls
  with the text ([ADR
  0014](decisions/0014-editor-and-title-bar-refinements.md), [ADR
  0017](decisions/0017-scrolling-blame-and-no-aws-pane.md), [ADR
  0037](decisions/0037-full-width-tab-bar.md)). Each feature's own
  actions live in its pane's context menu; the menu bar has no Git, Tofu
  or AWS menu.
- No inspector panel. Details show in the main area or in popovers.
- **Launch** reopens the most recently opened folder (after restoring any
  windows); the welcome window shows only when there is no folder to open.

## Files

- A lazy **sidebar tree** with git status badges, each file's size at the
  right of its row ([ADR 0020](decisions/0020-file-sizes-in-the-tree.md)),
  and a **Favorites** (bookmarks) section. **Search** is the
  Power Menu ([ADR 0041](decisions/0041-power-menu.md)), which lists every
  result itself and leaves the tree alone: with no prefix (Command-F) the
  lines that contain the text, `@` (Command-P) finds a file and opens it in
  a tab, `/` file names and then lines,
  `/old => new` (Option-Command-F) replaces in a line, a file or the
  project, `#` finds commits by message or hash, and in OpenTofu projects
  `%` finds resources and outputs in every root's state
  ([ADR 0028](decisions/0028-opentofu-workspaces-and-state.md)). `:tree`,
  `:term`, `:git` and `:tofu` go to a view. In a file or text search a word
  like `.tf` or `*.tfvars` narrows to that file type
  ([ADR 0023](decisions/0023-file-type-search.md)). Dotfiles
  always show. File operations are keyboard shortcuts (⌘N, ⇧⌘N, ⌘R,
  ⌘⌫) and context-menu items. The only button is a menu icon (two
  left-aligned lines, the lower shorter) at the right of the EXPLORER title, always shown, whose menu holds New
  File, New Folder, Refresh, Collapse All and Reveal in Finder.
- Single-click previews a file (a preview tab, replaced on the next
  single-click). Double-click opens it as a permanent tab.
- Previews for Markdown (rendered), JSON, YAML, HCL, plain text and other
  config files.

## Editor

- A **full editor** built on our **own TextKit 2 wrapper** (NSTextView),
  with **standard Mac keys**. No Vim mode.
- **Tree-sitter** highlighting, folding and breadcrumbs. Find is the
  Power Menu's search and replace (Command-F,
  [ADR 0041](decisions/0041-power-menu.md),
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
  skipped, and each can be turned off in Settings › Tools. `swiftc`,
  `bash` and, without ESLint, Node check syntax ([ADR
  0038](decisions/0038-focused-file-problems-and-syntax-checks.md)). Language
  servers (type errors, completion) are not planned yet
  ([ADR 0031](decisions/0031-more-languages-and-external-linters.md)).

## Git

| Topic | Decision |
|---|---|
| Staging | **File-level first.** Hunk staging comes in a later phase. Line-level staging is not planned. |
| Diff view | **Inline first**, with syntax highlighting and word-level changes. Side-by-side comes later. |
| Status bar | The branch and sync items open popups with more data and actions: switch and create branches, sync, pull, push, fetch ([ADR 0024](decisions/0024-git-service-and-status-bar-git-popups.md)). |
| History and branches | The Git pane is one page: branch, staged files, changes and recent commits, a commit opening in place to its files ([ADR 0040](decisions/0040-plain-text-panes.md)); the full History and Branches views open from its menus; commit detail in the editor area; fetch, pull and push run in the background with progress and Retry in Terminal for credentials; pull is fast-forward only unless Settings says rebase ([ADR 0025](decisions/0025-git-history-branches-and-streamed-remotes.md)). |
| Everything else | As in the brief: status, commit, history, branches, fetch/pull/push, incoming/outgoing, confirmed discards. |

## AWS (carried over)

- The profile applies **only to processes Meridian starts**: its own
  commands *and* new sessions in the embedded terminal. It never touches the
  user's other shells or `~/.aws`.
- **Remembered per project** and visible in the OpenTofu pane, under the workspace, with a menu of the profiles in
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
- **The pane is one page**: workspace, AWS profile, the resources as an
  expandable tree, and the outputs
  ([ADR 0040](decisions/0040-plain-text-panes.md)).
- **Validate, fmt and plan** live in the OpenTofu pane's context menu (no
  Tofu menu); validate's problems join the editor's, fmt runs at once and
  the pane says *Formatted*, and a plan streams its output into the editor
  area, where the structured view then takes its place
  ([ADR 0046](decisions/0046-direct-fmt-and-plan-output-in-the-editor-area.md)). Meridian refuses to run `tofu apply` or `destroy` at all;
  its hand-off is a copied command for a saved plan
  ([ADR 0029](decisions/0029-opentofu-validate-fmt-plan.md)).

## Notifications

macOS notifications fire when a long-running operation finishes while
Meridian is in the background (tofu plan, push/pull/fetch), and when an SSO
session is about to expire or has expired.

## Scale targets (carried over)

Meridian must stay responsive with **10k+ file monorepos with long history**
and **tofu states with thousands of resources and nested modules**.
