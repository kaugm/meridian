# Meridian Architecture

Read with [REQUIREMENTS.md](REQUIREMENTS.md) and the ADRs in
[decisions/](decisions/). The work is split into phases in [phases/](phases/).

## 1. Shape of the app

```
 mrd ~/infra ──► open -b dev.meridian.app ~/infra
                          │  application(_:open:) → openWindow(value: ProjectRef)
                          ▼
 ┌─ Project window ───────────────────────────────────────────────────────┐
 │ Toolbar:  infra ▾   ⎇ main ▾   ☁ prod-admin · 1234… · 3h ▾   ◇ staging ▾│
 ├───────────┬────────────────────────────────────────────────────────────┤
 │ Sidebar   │  Editor tabs  [main.tf] [values.yaml●] [README.md]         │
 │ Files     │  breadcrumb: spec › template › containers[0]               │
 │ Git       │  ┌gutter┬──────────────────────────────────────────┐       │
 │ Tofu      │  │  12  │ …                                         │       │
 │ AWS       │  └──────┴──────────────────────────────────────────┘       │
 │           ├────────────────────────────────────────────────────────────┤
 │           │  Terminal panel  [zsh — prod-admin] [+]                    │
 └───────────┴────────────────────────────────────────────────────────────┘
 MenuBarExtra: ☁ prod-admin · expires 3h  (Re-login, Verify, Switch…)
```

- **One `ProjectModel` per window** (`@MainActor @Observable`). It owns the
  feature stores (`FilesStore`, `EditorStore`, `GitStore`, `TofuStore`,
  `AWSStore`, `TerminalStore`) and the window's `ExecutionContext`.
- **Stores call actor services** (`GitService`, `TofuService`,
  `AWSService`), which run CLI tools through `Exec`. Results return as
  value types, and stores publish them.
- **Laziness**: a feature's service starts on first use (opening its sidebar
  mode, or the toolbar needing it). At window open the only call is
  `git rev-parse` for the branch item. AWS identity is checked after a
  profile is chosen or restored, never on a timer.
- **Idle cost ≈ 0**: no polling. Updates come from FSEvents, process exit
  and user actions. The only timer is the SSO-expiry countdown, which ticks
  once a minute only while a profile is active.

## 2. Package layout

```text
meridian/
├── Package.swift
├── build-app.sh                  release build → build/Meridian.app (+ --install)
├── Resources/                    AppIcon.svg/.icns, highlight themes, Markdown CSS
├── Sources/
│   ├── Meridian/                 app target: @main App, scenes, MenuBarExtra
│   │   ├── Commands/             MeridianAction + MeridianCommands (every action, the menu bar)
│   │   ├── Settings/             the Settings window over AppSettings
│   │   ├── Shell/                ProjectModel, window, sidebar, toolbar, bottom panel, CommandFailure
│   │   ├── Files/  Editor/  Git/  Tofu/  AWS/  Terminal/   feature UI (SwiftUI + representables)
│   │   ├── Debug/                smoke test, exec check, file tree benchmark
│   ├── mrd/                      CLI launcher (tiny, Foundation only)
│   ├── MeridianCore/             Exec, ExecutionContext, SearchPath, AppSettings, ProjectConfig (.meridian.toml),
│   │                             FileTree, DirectoryReader, FileVisibility, FuzzyMatch, FileOperations, FileIndex,
│   │                             TextFile (encodings, line endings, atomic save), RecoveryStore, ShellLaunch,
│   │                             ProjectState persistence, FSEvents/FileWatcher, Notifier
│   ├── MeridianSyntax/           SwiftTreeSitter wrapper, language registry, highlight/fold/outline queries
│   ├── MeridianFormats/          JSON parser/DOM/formatter, YAML validation + re-indent, Markdown → HTML
│   ├── MeridianEditor/           TextKit 2 CodeEditor (AppKit), gutter, folding, highlighting bridge
│   ├── MeridianGit/              git adapter, porcelain v2 + diff parsers, word diff, (later) patch builder
│   ├── MeridianAWS/              INI reader, profile model, STS/SSO, expiry
│   └── MeridianTofu/             project detection, workspace, state/plan JSON models
└── Tests/                        one test target per library; fixtures under Tests/Fixtures
```

**Rules**: library targets have **no SwiftUI dependency** except
`MeridianEditor` (AppKit only), so all logic is unit-testable. Feature
libraries never import each other. The app target composes them. Cross-
feature navigation (for example from a diff or a tofu diagnostic to the
editor at line:col) goes through `ProjectModel.open(_ location:)`.

## 3. Cross-cutting systems

### Exec

`Exec` is an actor (`Exec.shared`).

- `run(tool, args, in:, context:, options:) async throws(ExecError) ->
  ExecResult` and `stream(...) -> AsyncThrowingStream<OutputLine, Error>`.
  `ExecError` carries a summary and details (stderr) for the shared
  `CommandFailureView`.
- It resolves the tool's path once. GUI apps don't inherit the shell
  `PATH`, so Meridian captures the **login-shell PATH** at launch
  (`$SHELL -l -c 'printf %s "$PATH"'`, as vtx's `CommandMenu` does) and
  merges in the PATH passed by `mrd` (`SearchPath.merge`: login shell, then
  `mrd`'s caller, then Homebrew and system fallbacks). Settings › Tools can
  set an explicit path per tool, which wins over the search.
- It applies the `ExecutionContext` (ADR 0004). For git it also sets
  `GIT_OPTIONAL_LOCKS=0` on background reads and `GIT_TERMINAL_PROMPT=0`.
- It supports cancellation (SIGTERM, then SIGKILL after 2 s), timeouts and
  stderr capture, with an `os_signpost` interval per command. A missing tool
  shows a friendly empty state (`ToolMissingView`) with an install hint;
  the app-wide `ToolStatusStore` caches lookups.
- **Interactive commands** (`aws sso login`, git credential or passphrase
  prompts, `tofu init` with prompts) run in a **new embedded terminal tab**
  so the user sees and answers them.

### Menus, shortcuts, discoverability

There is no palette. Every action lives in the **menu bar**, with its
shortcut, in `File/Edit/View/Go/Git/Tofu/AWS/Window` menus defined with
`CommandMenu`. Actions are also reachable from **toolbar items**, **context
menus** and **inline buttons** in each view. One `MeridianCommands` type
defines each action once (a `MeridianAction`: title, shortcut, enablement,
optional checkmark, and the phase it arrives in), and `ActionMenuItem` and
`ActionButton` render it in menus, context menus and buttons, so labels and
shortcuts can't drift. Menus reach the key window's `ProjectModel` through
the `project` focused value. Help › Search finds any menu item for free.

### Confirmations

- **Alert with Cancel as default** for discarding a file, deleting a
  branch, `tofu fmt`, switching a workspace for a folder, and `tofu init`.
- **Typed confirmation sheet** (type the branch or file name) for discard
  all and deleting an unmerged branch.

### File watching

One **FSEvents** stream per project (`DirectoryWatcher`), with a 150 ms
latency as its debounce, reports changed *directories* (not files; `.git`
is skipped) and drives the file tree (each changed folder that is listed is
read again, keeping expansion and selection), git status refresh and reloads of unmodified open buffers. A single
`FileWatcher` (from vtx) watches each open file, to detect on-disk changes
to dirty buffers.

### Persistence

| What | Where |
|---|---|
| App settings | `AppSettings` (`@Observable`, writes through to UserDefaults `dev.meridian.app`), edited in the Settings window |
| Per-project overrides (default profile, tofu roots, excluded dirs) | `.meridian.toml` in the repo, read-only to the app |
| Per-project state (AWS profile, tofu workspace view, favorites, open tabs, panel sizes) | `ProjectState` in `Application Support/Meridian/projects/<hash>.json` (hash: first 16 bytes of SHA-256 of the canonical path), saved 0.5 s after a change and when the window closes |
| Recent projects | `NSDocumentController` recents + Application Support |
| Unsaved-buffer recovery | `Application Support/Meridian/recovery/` |

## 4. Feature designs

### Files

- **Tree**: `MeridianCore.FileTree` keeps lazily listed folders (each is
  read with `readdir` only when first expanded) and flattens them into
  `FileRow`s. An `NSTableView` (`FileTreeTable`) shows the rows and applies
  each change as one inserted/removed span. The Phase 02 benchmark measured
  SwiftUI `List` at 240–390 ms to show a 10k folder and the table at
  ~65 ms (ADR 0005).
- Inside a repo, one cached `git ls-files -o -i --exclude-standard
  --directory` call lists the *ignored* paths (an ignored folder is one
  line, never descended into), refreshed after file changes. The built-in
  excludes (`.terraform`, `node_modules`) and `.meridian.toml`'s `[files]
  exclude` count as ignored too; `.git` and `.DS_Store` are never shown.
  View › Show Hidden Files and Show Ignored Files (dimmed) are per project.
- A filter field (Shift-Command-O) fuzzy-matches names across the whole
  project, from an index built on first use (`git ls-files -co
  --exclude-standard`, or a walk outside a repo), and shows matches with
  their folders. Favorites appear as a section above the tree, saved per
  project and reordered by dragging.
- Git badges (M/A/D/R/U and conflicted) come from the cached status
  snapshot, and roll up to parent folders.
- **Preview**: single-click opens a preview tab (italic title) in the
  editor; editing it or double-clicking makes it permanent. Binary files
  (a NUL in the first 8000 bytes) get a notice instead of text. Markdown
  has a rendered/source toggle (Phase 04).

### Editor

See ADR 0002. `MeridianEditor.CodeEditorView` is the editor (a TextKit 2
`CodeTextView`, a line-number gutter beside it, and a `LineIndex` updated
per edit); the app's `Buffer` owns one per open tab, with its own undo
manager, so switching tabs keeps caret, scroll and undo. `EditorStore`
holds the tabs. Files are read and written by `MeridianCore.TextFile`:
encoding (UTF-8, UTF-16 with BOM, Windows-1252 fallback), BOM and line
endings are detected, the buffer works with `\n`, and saving converts back
and replaces the file atomically, keeping permissions and following
symlinks.

Tabs show a dirty dot (cleared again when undo returns to the saved
text). A `FileWatcher` per buffer follows the file: a clean buffer reloads,
a dirty one shows *Keep mine / Reload / Compare* (Compare opens the diff
view from Phase 06). Dirty buffers are snapshotted to `RecoveryStore` 2 s
after typing stops and at least every 30 s; a project opening with
snapshots left over offers to restore them. Closing a tab, a window
(`WindowCloseGuard`) or the app with unsaved changes asks first. Editing
commands (Toggle Comment, Shift Right/Left) are responder-chain actions on
`CodeTextView`; Find uses the native `NSTextFinder` bar.

JSON/YAML tools appear in an **editor toolbar strip** and the **Format
menu**: Validate, Format, Minify, Re-indent, Fold all / Unfold all, and Go
to key… (a popover listing key paths). Diagnostics appear in the gutter, as
underlines, and in a **Problems** popover.

### Terminal

- A bottom panel with tabs (`TerminalStore`), each a `TerminalSession`
  owning a SwiftTerm `LocalProcessTerminalView` subclass ported from vtx's
  `TerminalPane` (no split tree). The session keeps its view while the tab
  is open, so hiding the panel or switching tabs keeps the screen. Each tab
  starts the user's login shell in the project root (or the folder of
  "Open in Terminal Here").
- `MeridianCore.ShellLaunch` (vtx's **shell integration**) builds the
  command line and environment: an OSC 7 working-directory hook loaded
  through `ZDOTDIR` (zsh), `--rcfile` (bash) or `XDG_DATA_DIRS` (fish),
  never touching dotfiles; `TERM_PROGRAM=Meridian`; the captured login
  `PATH`; and the window's AWS profile with credential variables removed.
  The viewed tofu workspace is *not* passed to shells, and git may prompt
  (`ExecutionContext.Purpose.interactive`).
- Tab titles: the directory from OSC 7, or the foreground program (the
  pty's process group, polled every second), which also drives the
  "something is running" questions on closing a tab, window or the app.
- `runInteractive(_:context:)` runs one command (`shell -l -c`, arguments
  quoted) in a new tab and returns its exit status; the tab stays open.
- Colors come from Terminal.app's default profile (vtx's `TerminalProfile`)
  and follow light/dark mode.
- A profile change marks existing tabs as stale (ADR 0004): a banner
  offers a new terminal with the current profile.
- Control-` toggles focus between the terminal and the editor; Escape is
  never taken from the terminal.

### Git

- **Status** from `git status --porcelain=v2 -z --branch` (branch,
  upstream, ahead/behind, entries). It refreshes on FSEvents and after
  Meridian's own git calls, coalesced, so there is never more than one call
  in flight.
- **Changes view**: Staged and Unstaged sections with checkboxes, plus
  Stage / Unstage / Discard on hover and in context menus. The commit
  message box (with amend) sits at the top, as in VS Code.
- **Diff view**: a read-only TextKit 2 view. The unified diff is parsed into
  file, hunk and line records, and paired removed/added runs get a
  word-level diff, so **modified** lines look different from pure
  additions and removals. Tree-sitter highlights the file's language.
  Gutter columns show old and new line numbers. Inline first; side-by-side
  in Phase 11.
- **History**: `git log` paged 200 commits at a time, with commit details
  and per-file diffs.
- **Branches** (switch, create, delete, with dirty-tree checks) and
  **Remote** (fetch/pull/push with progress, and incoming/outgoing from
  `@{u}...HEAD`).
- **Hunk staging (Phase 11)**: a patch builder that keeps the selected
  hunks, turns everything else into context, and pipes the result to
  `git apply --cached --recount` (reverse for unstage, worktree reverse for
  discard).

### AWS

- An INI reader for `~/.aws/config` and section names in `credentials`.
  Profiles are typed as SSO, assume-role, static or process.
- The **AWS sidebar mode** lists profiles with a search field and a
  type icon, and marks the active one. The detail view shows identity from
  `aws sts get-caller-identity --output json` (account, ARN, user ID), the
  SSO session's expiry, and fix buttons matched to the error class
  (**Log in with SSO** opens `aws sso login --profile X` in a terminal tab).
- **Menu bar extra** shows the active profile of the frontmost project
  window, a countdown, Verify and Re-login. A notification fires 15 minutes
  before expiry and again at expiry.

### Tofu

- **Detection**: root modules (`*.tf`/`*.tofu`), several per repo, listed
  in the Tofu sidebar. Overrides can come from `.meridian.toml`.
- **Workspaces**: `tofu workspace list/show`. Viewing a workspace is scoped
  with `TF_WORKSPACE`; switching it for the folder is a separate, confirmed
  action.
- **State**: `tofu show -json` (one process), parsed into a lazy DOM and
  indexed by module path. The tree groups resources by module, with
  search/filter by address, type or attribute value. An attribute view uses
  the JSON outline component, with sensitive values masked. If that fails,
  it falls back to `tofu state list` plus `state show`.
- **Validate/fmt**: `tofu validate -json` produces clickable problems that
  open the editor at the range. `tofu fmt -check -diff` shows a diff preview
  before a confirmed `tofu fmt`.
- **Plan**: `tofu plan -out=<session tmp> -input=false` with streamed
  output in a sheet, then `tofu show -json plan` drives a structured view
  grouped by create / update / replace / destroy / read (`+ ~ ± −`). It has
  a summary bar, attribute-level before/after diffs and masked sensitive
  values. A notification fires on completion when the window is in the
  background. **There is no apply action anywhere.** *Save plan…* and
  *Copy apply command* (for a saved plan) are the hand-off to the terminal.

## 5. Performance budget

| Path | Target |
|---|---|
| Launch to usable window | < 400 ms (cold), < 150 ms (warm) |
| Idle CPU | ~0%, no polling |
| Idle memory | < 120 MB for a window with no files open |
| Expanding a 10k-entry directory | < 100 ms to first rows, 60 fps scrolling |
| Typing in a 5 MB YAML | no visible latency (highlight only visible range) |
| Tofu state with 5k resources | tree visible < 1 s after `tofu show -json` returns |
| Git status on a 10k-file repo | never blocks the UI; stale badges are acceptable briefly |

Measure with `os_signpost` intervals (exec, parse, highlight, status) and
Instruments.

## 6. Dependencies

| Dependency | Use | Trade-off |
|---|---|---|
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | embedded terminal | Already proven in vtx. |
| [swift-cmark](https://github.com/swiftlang/swift-cmark) | Markdown → HTML | Already in vtx. |
| [SwiftTreeSitter](https://github.com/ChimeHQ/SwiftTreeSitter) + grammar packages | highlighting, folding, outline | C code, +1–3 MB. Standard choice for Swift editors. |
| [Yams](https://github.com/jpsim/Yams) | YAML validation | libyaml (C). Used for validation only, never for re-serializing. |
| TOMLDecoder (pure Swift) | `.meridian.toml` | Small, Codable. |

Not used: TCA, CodeEditSourceEditor, STTextView, Sparkle (no distribution
yet), swift-argument-parser (`mrd` takes a path, `--new-window`, `--wait`
and `--version`).

## 7. The `mrd` launcher

`mrd [path] [--new-window]`:

1. Resolves `path`, defaulting to the current directory.
2. Runs `open -b dev.meridian.app 'meridian://open?path=<abs path>&…'`.
   LaunchServices launches the app or delivers the URL to the running one
   as an Apple event; `open --args` would be dropped by a running app, so
   `--new-window` and the caller's environment travel in the URL. The app's
   delegate decodes it as a `LaunchRequest` and turns it into
   `openWindow(value: ProjectRef)`, or focuses the existing window for that
   project. (`--project <path>` launch arguments still work when the binary
   is run directly.)
3. Passes the caller's `PATH` and any `AWS_*` *names present* (never
   values), so the app can warn about env credentials.

`--wait` is reserved for using Meridian as `GIT_EDITOR` later.

## 8. Reuse from vtx (`~/dev/vtx_terminal`)

| vtx source | Meridian destination | Effort |
|---|---|---|
| `TerminalPane.swift` (SwiftTerm view, delegate, OSC 7 handling) | `Terminal/TerminalSessionView` | Port: drop the split-tree `Pane` base and wrap in a representable |
| `ShellIntegration.swift` (zsh/bash/fish bootstrap, env construction) | `MeridianCore/ShellLaunch` | Port: keep OSC 7, drop vtx-only OSC 6973 features, add `ExecutionContext` env |
| `TerminalProfile.swift` (Terminal.app colors, light/dark) | terminal theme | Copy |
| `MarkdownPane.swift` (cmark-gfm → HTML, theme CSS, scripts off, front matter table) | `MeridianFormats/Markdown` + `Editor/MarkdownPreview` | Port: same rendering, SwiftUI representable |
| `FileWatcher` (in `MarkdownPane.swift`) | `MeridianCore/FileWatcher` | Copy |
| `CommandMenu.runInBackground` (login-shell PATH) | `Exec` PATH capture | Adapt |
| `Config` + `SettingsView` pattern | `Settings` model (`@Observable` + UserDefaults) | Adapt |
| `build-app.sh` | `build-app.sh` (adds the `mrd` binary and symlink) | Adapt |
| `CLAUDE.md` conventions | Meridian `CLAUDE.md` | Adapt |

Code is copied, not shared through a package. A shared `VTXKit` package is
worth it only if both apps keep changing the same files.

## 9. Testing

- **Unit** (Swift Testing): parsers (porcelain v2, unified diff, word diff,
  AWS INI, tofu state and plan JSON, JSON parser conformance, YAML re-indent
  golden files), `ExecutionContext` env construction, `mrd` argument
  handling.
- **Integration**: temp git repos (status, staging, commit, and the patch
  builder against real `git apply`), fixture `tofu show -json` files, and a
  fake `aws` script on `PATH`.
- **UI**: a manual checklist per phase (each phase file's acceptance
  criteria). Snapshot tests of complex SwiftUI views only where layout keeps
  breaking.
- The gate for every phase: `swift build` with no warnings and
  `swift test` green.
