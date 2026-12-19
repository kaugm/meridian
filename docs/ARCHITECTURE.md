# Meridian Architecture

Read with [REQUIREMENTS.md](REQUIREMENTS.md) and the ADRs in
[decisions/](decisions/). The work is split into phases in [phases/](phases/).

## 1. Shape of the app

```
 mrd ~/infra ──► open -b dev.meridian.app ~/infra
                          │  application(_:open:) → openWindow(value: ProjectRef)
                          ▼
 ┌─ Project window ───────────────────────────────────────────────────────┐
 │ ● ● ●                                                                  │
 │  main.tf ×  values.yaml ●                                           +  │
 ├────────────────────────────────────────────────┬───────────────────────┤
 │ main.tf                                        │ files  git  tofu    ▯ │
 │  12 │ …                                        │ ▸ modules             │
 │  13 │ …                                        │   main.tf             │
 │     │                                          │                       │
 ├────────────────────────────────────────────────┴───────────────────────┤
 │ ⎇ main ☁ dev  envs/dev/main.tf  12:4              HCL  LF  ▤ ⎇ ◇ ☁ ▭ │
 └────────────────────────────────────────────────────────────────────────┘
   editor tabs span a row under the empty title bar (ADR 0045); under it one side pane
   (a view over the terminal, ADR 0039); controls in the status bar;
   1 pt draggable separators (ADR 0006, ADR 0007)
```

- **One `ProjectModel` per window** (`@MainActor @Observable`). It owns the
  feature stores (`FilesStore`, `EditorStore`, `GitStore`, `TofuStore`,
  `AWSStore`, `TerminalStore`) and the window's `ExecutionContext`.
- **Stores call actor services** (`GitService`, `TofuService`,
  `AWSService`), which run CLI tools through `Exec`. Results return as
  value types, and stores publish them.
- **Laziness**: a feature's service starts on first use (opening its sidebar
  mode). At window open the only call is `git rev-parse`, which the file
  tree needs to know whether it is in a repository. AWS identity is checked after a
  profile is chosen or restored, never on a timer.
- **Idle cost ≈ 0**: no polling. Updates come from FSEvents, process exit
  and user actions; switching back to the app re-reads nothing
  ([ADR 0033](decisions/0033-event-driven-refresh.md)). The only timer is
  the SSO-expiry countdown, which ticks once a minute only while a profile
  is active.

## 2. Package layout

```text
meridian/
├── Package.swift
├── build-app.sh                  release build → build/Meridian.app (+ --install)
├── Resources/                    AppIcon.svg/.icns, Markdown CSS
├── Sources/
│   ├── Meridian/                 app target: @main App, scenes
│   │   ├── Commands/             MeridianAction + MeridianCommands (every action, the menu bar)
│   │   ├── Settings/             the Settings window over AppSettings
│   │   ├── Shell/                ProjectModel, window, side pane, separators, TitleBar, TabBar, StatusBar, CommandFailure
│   │   ├── Files/  Editor/  Git/  Tofu/  AWS/  Terminal/   feature UI (SwiftUI + representables)
│   │   ├── Lint/                 LintStore: runs the linters on open files (ADR 0031)
│   │   ├── Debug/                benchmarks
│   ├── mrd/                      CLI launcher (tiny, Foundation only)
│   ├── MeridianCore/             Exec, ExecutionContext, SearchPath, AppSettings, ProjectConfig (.meridian.toml),
│   │                             FileTree, DirectoryReader, FileVisibility, FuzzyMatch, FileTypeQuery, FileOperations, FileIndex,
│   │                             TextFile (encodings, line endings, atomic save), RecoveryStore, ShellLaunch,
│   │                             ProjectState persistence, FSEvents/FileWatcher, Notifier
│   ├── MeridianSyntax/           SwiftTreeSitter wrapper, language registry, highlight/fold/outline queries
│   ├── MeridianFormats/          JSON parser/lazy DOM/formatter, YAML validation (Yams) + re-indent, outlines, Markdown → HTML
│   ├── MeridianEditor/           TextKit 2 CodeEditor (AppKit), gutter, folding, highlighting bridge
│   ├── MeridianGit/              GitService (via Exec), porcelain v2 + diff parsers, word diff, badges, (later) patch builder
│   ├── MeridianAWS/              INI reader, profile model, STS/SSO, expiry
│   ├── MeridianTofu/             root detection, init check, workspaces, state index and search,
│   │                             sensitive mask, source locator, TofuService (via Exec)
│   └── MeridianLint/             linter definitions, report parsers → Diagnostic, LintService (via Exec)
└── Tests/                        one test target per library; fixtures beside each (e.g. MeridianTofuTests/Fixtures)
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
  (`$SHELL -l -c 'printf %s "$PATH"'`, as vtx's `CommandMenu` does). The
  last capture is kept in `login-path.txt` and used until the new one is
  in, so commands at launch don't wait for the user's profile (ADR 0033).
  It merges in the PATH passed by `mrd` (`SearchPath.merge`: login shell, then
  `mrd`'s caller, then Homebrew and system fallbacks). Settings › Tools can
  set an explicit path per tool, which wins over the search.
- It applies the `ExecutionContext` (ADR 0004). For git it also sets
  `GIT_OPTIONAL_LOCKS=0` on background reads and `GIT_TERMINAL_PROMPT=0`.
- It refuses `tofu`/`terraform` `apply` and `destroy` before launching
  anything (`CommandGuard`, ADR 0029).
- It supports cancellation (SIGTERM, then SIGKILL after 2 s; SIGINT first
  with `interruptGrace`, as for `tofu plan`), timeouts and
  stderr capture; `stream` ends a line at `\n` or a lone `\r` (progress), with an `os_signpost` interval per command. A missing tool
  shows a friendly empty state (`ToolMissingView`) with an install hint;
  the app-wide `ToolStatusStore` caches lookups.
- **Interactive commands** (`aws sso login`, git credential or passphrase
  prompts, `tofu init` with prompts) run in a **new embedded terminal tab**
  so the user sees and answers them.

### Menus, shortcuts, discoverability

General actions live in the **menu bar**, with
their shortcuts, in `File/Edit/View/Go/Window` menus. Git, OpenTofu and
AWS have no menus (ADR 0017): each feature pane's context menu lists its
actions (`MeridianCommands.actions(for:)`). Actions are also reachable
from **context menus** and **inline buttons** in each view; the tab
bar under the empty title bar carries the editor's tabs (ADR 0045), the side pane's title
row opens a menu of its views (Explorer, Git, OpenTofu), and the status
bar reports, with the side pane's toggle as its last item (ADR 0007, ADR
0016, ADR 0039, ADR 0042). Icon-only buttons pass `iconSize` to
`ActionButton`, which fits SF Symbols and drawn `ModeGlyph`s to one square.
Everything is also in the **Power Menu** (ADR 0041), a `StatusMenuPopup`
in the middle of the window. `PowerMenuModel` holds the chosen row and
takes the keys before the text field; the line's prefix
(`MeridianCore.PaletteInput`) picks a mode, and `CommandPalette` (app
target) builds the rows from the same definitions
(`MeridianCommands.paletteActions`) and from the git and tofu command
lines that `MeridianGit.GitCommandLine` and `MeridianTofu.TofuCommandLine`
read. One `MeridianCommands` type
defines each action once (a `MeridianAction`: title, shortcut, enablement,
optional checkmark, and the phase it arrives in), and `ActionMenuItem` and
`ActionButton` render it in menus, context menus and buttons, so labels and
shortcuts can't drift. Menus reach the key window's `ProjectModel` through
the `project` focused value. Help › Search finds any menu item for free.

### Confirmations

- **Alert with Cancel as default** for discarding a file, deleting a
  branch, switching a workspace for a folder, and `tofu init`.
- **Typed confirmation sheet** (type the branch or file name) for discard
  all and deleting an unmerged branch.

### File watching

One **FSEvents** stream per project (`DirectoryWatcher`), with a 150 ms
latency as its debounce, reports changed *directories* (not files; `.git`
is skipped) and drives the file tree (each changed folder that is listed is
read again, keeping expansion and selection), git status refresh, OpenTofu root detection
when the change can affect roots, and reloads of unmodified open buffers.
A second stream on the git folder catches commits, checkouts and fetches
made outside Meridian. Becoming active re-reads nothing (ADR 0033). A single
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
  read with `getattrlistbulk`, which also gives file sizes, only when
  first expanded; ADR 0020) and flattens them into
  `FileRow`s. An `NSTableView` (`FileTreeTable`) shows the rows and applies
  each change as one inserted/removed span. The Phase 02 benchmark measured
  SwiftUI `List` at 240–390 ms to show a 10k folder and the table at
  ~65 ms (ADR 0005).
- **Sticky folders**: while the tree scrolls, the expanded folders that
  contain the top rows are pinned over it (`StickyFolderHeader`); which
  ones, and how far the deepest is pushed up, is pure geometry in
  `MeridianCore.StickyFolders` (ADR 0021).
- Inside a repo, one cached `git ls-files -o -i --exclude-standard
  --directory` call lists the *ignored* paths (an ignored folder is one
  line, never descended into), refreshed after file changes. The built-in
  excludes (`.terraform`, `node_modules`) and `.meridian.toml`'s `[files]
  exclude` count as ignored too; `.git` and `.DS_Store` are never shown.
  Dotfiles always show, and so do files git ignores one by one, outside
  any ignored folder (`.terraform.lock.hcl`, `*.tfvars`), dimmed; View ›
  Show Ignored Files (dimmed) reveals the rest and is per project.
- Rows are indented per level, with no indent guide lines, and each has
  its icon (`FileIcon`: drawn outline folders, bundled Material Icon
  Theme SVGs for file types; ADR 0009). The
  selection is a rounded accent wash drawn by `FileRowView` (ADR 0008);
  the row under the pointer gets a lighter full-width wash, tracked by one
  tracking area on `FileTableView` (ADR 0019). A SwiftUI row for the
  opened folder sits above the table.
- Search is the Power Menu's (ADR 0041), which lists the results and leaves
  the tree alone; `FilesStore` runs it over one index (built on first use
  from `git ls-files -co --exclude-standard`, or a walk outside a repo).
  `@` (Command-P) fuzzy-matches file names, or whole paths when the query
  has a `/`; `/` matches names the same way, folders included, then searches text as no prefix (Command-F) does: with
  `MeridianCore.TextSearch` off the main actor (files over 2 MB and binary
  files skipped, 1,000 matches at most). `MeridianCore.FileTypeQuery`
  splits type words (`.tf`) out of either query and narrows the files to
  those types (ADR 0023). `PaletteReplacement` splits `old => new`, and
  `ProjectModel.replace` (`Files/SearchReplace.swift`) runs
  `TextSearch.replace` over a line, a file or every file the search read:
  open tabs as one undoable edit in the editor, other files through
  `TextFile` off the main actor. The search reads unsaved tabs' text in
  place of their files. Commits are searched by `GitStore.searchCommits`
  and state by `TofuStore.searchStates`. Favorites appear as a section above the tree, saved per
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
after typing stops and at least every 30 s; a large file (8 MB and up) at
most once a minute, since each snapshot rewrites the whole text, and any
text not yet written is written when the window closes. A snapshot is the
raw text beside a small JSON record, not JSON-escaped text. A project
opening with snapshots left over offers to restore them. To notice undo back to
the saved text, a buffer keeps a `TextDigest` (length and SHA-256) of
what was saved, not a copy of it. Closing a tab, a window
(`WindowCloseGuard`) or the app with unsaved changes asks first. Editing
commands (Toggle Comment, Shift Right/Left) are responder-chain actions on
`CodeTextView`. Find is the Power Menu's text search (ADR 0041); Find
Next/Previous use `NSTextFinder` with the find pasteboard.

**Highlighting** (ADR 0003). `MeridianSyntax.SyntaxHighlighter` keeps one
tree-sitter tree per buffer: files up to 256 KB parse on the main actor
when opened, larger ones in the background (shown plain until the tree
arrives, under a second for 5 MB); each edit is then applied to the tree and
reparsed incrementally on the main actor (about 4 ms per keystroke in a
5 MB YAML, release build). Highlight queries are our own, per language, and
map captures to a small set of `SyntaxRole`s. `CodeEditorView` doesn't know
about tree-sitter: it asks a `TextColoring` (the app's `SyntaxColoring`)
for colours through TextKit 2's `renderingAttributesValidator`, which runs
only for laid-out (visible) lines and doesn't touch the text storage or
undo. When the tree changes, the changed range is recoloured; the visible
lines in it are redrawn at once. Colours come from `SyntaxTheme`:
Ayu Light's token colours (ADR 0009) or, in dark mode, Meridian's own
Ember palette (ADR 0043), picked by the theme in Settings › General (ADR 0034). The languages
are JSON, YAML, HCL, Bash, Markdown, Dockerfile, TOML, Python,
JavaScript and Swift (ADR 0031).

JSON/YAML tools (ADR 0026) are in the **Format menu** and the editor's
context menu: Validate, Format Document, Minify, Re-indent and Inspect
JSON; Go › Go to Key… opens a popup of key paths with values. Buffers are
checked off the main actor on load and 300 ms after typing, or three
times the last check's duration if that is longer, one check at a time
per buffer (`MeridianFormats`: `JSONParser`, `YAMLValidator`); the `Diagnostic`s
show as coloured gutter numbers, squiggles, and in `ProblemsStore`. The
status bar counts the focused file's and opens them in the Problems popup
(ADR 0038). JSON files from 8 MB open in
the JSON inspector (an outline over the lazy `JSONDocument`); multi-document
YAML gets a document item in the status bar.

**Linters** (ADR 0031). `LintStore` (one per window) runs the installed
linters on open files through `MeridianLint.LintService` and `Exec`:
ruff, ESLint, yamllint and SwiftLint read the live text on stdin when a
file opens and 600 ms after typing stops; TFLint reads its module from
disk on open and save. A project-local install (`node_modules/.bin`,
`.venv/bin`) wins over the search path. Syntax checks run the same way
(ADR 0038): `swiftc -parse`, `bash -n`, and `node --check` when ESLint
gives no report. Reports are parsed into
`Diagnostic`s with columns converted to UTF-16 and filed in
`ProblemsStore` as `.lint`; the buffer shows them with the last `tofu
validate`'s as its external problems. A missing linter is skipped, and
one that fails (no config) shows nothing and is logged once. Settings ›
Tools turns each one on or off.

### Terminal

- Always under the side pane's view, with tabs (`TerminalStore`), each a
  `TerminalSession` owning a SwiftTerm `LocalProcessTerminalView` subclass
  ported from vtx's `TerminalPane` (no split tree). The session keeps its
  view while the tab is open, so hiding the pane or switching tabs keeps
  the screen. Each tab
  starts the user's login shell in the project root (or the folder of
  "Open in Terminal Here").
- `MeridianCore.ShellLaunch` (vtx's **shell integration**) builds the
  command line and environment: an OSC 7 working-directory hook loaded
  through `ZDOTDIR` (zsh), `--rcfile` (bash) or `XDG_DATA_DIRS` (fish),
  never touching dotfiles; the prompt stays the user's, minus fixed text
  colours in zsh (ADR 0044); `TERM_PROGRAM=Meridian`; the captured login
  `PATH`; and the window's AWS profile with credential variables removed.
  The viewed tofu workspace is *not* passed to shells, and git may prompt
  (`ExecutionContext.Purpose.interactive`).
- Tab titles: the directory from OSC 7, or the foreground program (the
  pty's process group), checked when the user presses Return, Control-C
  or Control-Z or pastes, at each prompt (OSC 7), and before the
  "something is running" questions on closing a tab, window or the app;
  never on a timer (ADR 0033).
- `runInteractive(_:context:)` runs one command (`shell -l -c`, arguments
  quoted) in a new tab and returns its exit status; the tab stays open.
- A shell tab closes when its shell exits after reaching a prompt (or
  exits 0); one that fails earlier keeps its tab with the exit status.
  Closing the last tab starts a fresh shell in its place (ADR 0039).
- Colors are ayu's ANSI palette, text and cursor colours on the window's
  background (`TerminalProfile`, ADR 0009), following the app's theme (ADR 0034);
  the cursor shape and blink come from Terminal.app's default profile.
- A profile change marks existing tabs as stale (ADR 0004): a banner
  offers a new terminal with the current profile.
- Control-` moves focus between the terminal and the editor; Escape is
  never taken from the terminal.

### Git

- **Status** from `git status --porcelain=v2 -z --branch` (branch,
  upstream, ahead/behind, entries). It refreshes on FSEvents and after
  Meridian's own git calls, coalesced, so there is never more than one call
  in flight.
  `GitService` (an actor in MeridianGit, which depends on MeridianCore for
  `Exec`) runs it; the same status feeds the pane's changes, the Files
  tree's badges and the status bar (ADR 0024).
- **Status bar popups**: the branch item opens a popup with the branch,
  last commit, change counts, Show History, Switch Branch…, New Branch…
  and recent branches to switch to; the sync item opens Sync / Pull /
  Push / Fetch (ADR 0024, ADR 0025).
- **Pane page** (ADR 0040): the branch line, then Staged Changes, Changes
  and Recent Commits (`GitStore.recentCommits`) as bulleted lists, with
  Stage / Unstage / Discard on hover, in context menus and on Vim-like
  keys. The open commit is `GitStore.commitDetail`, whose files list under
  it. The commit message (with amend) is a popup (`CommitPopup`). The full
  History and Branches views (ADR 0025) replace the page from the menus.
- **Diff view**: a read-only TextKit 2 view, shown in the editor area in
  place of the selected tab (ADR 0024). The unified diff is parsed into
  file, hunk and line records, and paired removed/added runs get a
  word-level diff, so **modified** lines look different from pure
  additions and removals. Tree-sitter highlights the file's language.
  Gutter columns show old and new line numbers. Inline first; side-by-side
  in Phase 11.
- **History**: `git log` paged 200 commits at a time in git's default
  order (`GitLog`, NUL-terminated fields), in an AppKit table, filtered by
  message, author or path (Show File History). Commit detail
  (`GitCommitDetail`: `git show -s` and `git diff-tree` against the first
  parent) shows in the editor area; its files open the inline diff.
- **Branches** (switch with a stash offer when dirty, create from `HEAD`
  or any commit, delete with an alert or a typed name when unmerged, set
  upstream) and **Remote**: fetch/pull/push stream through `Exec.stream`
  with `--progress` (`GitRemoteCommand`, `GitProgress`), cancellable, with
  incoming/outgoing from `HEAD..@{u}` and `@{u}..HEAD`. With
  `GIT_TERMINAL_PROMPT=0` an authentication failure offers Retry in
  Terminal (`TerminalStore.runInteractive`), and `Notifier` reports
  results while Meridian is in the background (ADR 0025).
- **Hunk staging (Phase 11)**: a patch builder that keeps the selected
  hunks, turns everything else into context, and pipes the result to
  `git apply --cached --recount` (reverse for unstage, worktree reverse for
  discard).

### AWS

> **Built so far ([ADR 0030](decisions/0030-aws-profile-switcher-in-the-opentofu-pane.md)):**
> `AWSProfiles` reads profile names (and `region`) from `~/.aws/config`
> and section names from `credentials`; the OpenTofu pane's AWS Profile
> line is the profile switcher. The rest of this section is still the
> plan.

- An INI reader for `~/.aws/config` and section names in `credentials`.
  Profiles are typed as SSO, assume-role, static or process.
- The **AWS sidebar mode** lists profiles with a search field and a
  type icon, and marks the active one. The detail view shows identity from
  `aws sts get-caller-identity --output json` (account, ARN, user ID), the
  SSO session's expiry, and fix buttons matched to the error class
  (**Log in with SSO** opens `aws sso login --profile X` in a terminal tab).
- No menu bar extra: the profile line in the AWS pane carries the
  countdown, Verify and Re-login. A notification fires 15 minutes before
  expiry and again at expiry.

### Tofu

- **Detection** (`TofuRootFinder`): root modules (a backend, provider
  block or module calls, or `.terraform`; not folders only called as local
  modules), several per repo, chosen in the Tofu pane. `.meridian.toml`'s
  `[tofu] roots` replaces the search. `TofuInitStatus` decides from the
  files, or from tofu's errors, when `tofu init` is needed; it runs in a
  terminal tab after asking.
- **Workspaces**: `tofu workspace list` (run without `TF_WORKSPACE`).
  Viewing a workspace is scoped with `TF_WORKSPACE` **per root**
  (`ProjectState.tofuWorkspaces`; the window's context carries the shown
  root's); switching it for the folder is a separate, confirmed action
  (ADR 0028).
- **State**: `tofu show -json` (one process), parsed into a lazy DOM and
  indexed by module path (`TofuState`), cached per root and workspace in
  memory. The tree (`StateTree`, an `NSTableView` of the flat rows
  `TofuStateRows` makes) groups resources by module and expands a resource
  to its main attributes, with the outputs after it (ADR 0040). The
  selected resource shows in
  the editor area in the JSON inspector, with sensitive values masked
  (`SensitiveMask`) until revealed one by one. If `show -json` can't be
  used, it falls back to `tofu state list` plus `state show`. The title
  bar's search has a State scope over every root's state, by address,
  type or `attr=value` (ADR 0028).
- **Validate/fmt** (ADR 0029): `tofu validate -json` becomes
  `Diagnostic`s filed in `ProblemsStore` under the `.tofu` origin (kept
  apart from the editor's live checks), shown in the gutter of open
  buffers and the Problems popup, which opens the file at the range.
  `tofu fmt -recursive` runs at once, after saving the root's unsaved
  files, and shows as a check mark in the pane (ADR 0046); Format
  Document runs a `.tf` buffer through `tofu fmt -`.
- **Plan** (ADR 0029): `tofu plan -out=<window's plan folder> -input=false`
  streamed into the editor area in tofu's colours (`ANSIText`, ADR 0046), Cancel as SIGINT
  then SIGTERM; then `tofu show -json plan` (`TofuPlan`, `TofuAttributeDiff`)
  drives a structured view grouped by module or by replace / destroy /
  update / create / read (`± − ~ + ≤`). It has a summary bar,
  attribute-level before/after diffs and masked sensitive values. A
  notification fires on completion when the app is in the background.
  **There is no apply action anywhere**: `CommandGuard` makes `Exec` and
  the terminal refuse `tofu apply`/`destroy`, and tests enforce it.
  *Save plan…* and *Copy apply command* (for a saved plan) are the
  hand-off to the terminal. Plan files are deleted when the window closes.

## 5. Performance budget

| Path | Target |
|---|---|
| Launch to usable window | < 400 ms (cold), < 150 ms (warm) |
| Idle CPU | ~0%, no polling |
| Idle memory | < 120 MB for a window with no files open |
| Expanding a 10k-entry directory | < 100 ms to first rows, 60 fps scrolling |
| Typing in a 5 MB YAML | no visible latency (highlight only visible range; measured ~4 ms per keystroke) |
| Tofu state with 5k resources | tree visible < 1 s after `tofu show -json` returns |
| Git status on a 10k-file repo | never blocks the UI; stale badges are acceptable briefly |

Measure with `os_signpost` intervals (exec, parse, highlight, status) and
Instruments, and with the benchmarks (`--benchmark-file-tree`,
`--benchmark-editor`, `--benchmark-terminal`, `--benchmark-budgets`). Launch
milestones are logged by `LaunchTiming` (category `launch`). The latest
numbers, and the budgets not yet met, are in
[`PERFORMANCE.md`](PERFORMANCE.md).

## 6. Dependencies

| Dependency | Use | Trade-off |
|---|---|---|
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | embedded terminal | Already proven in vtx. |
| [swift-cmark](https://github.com/swiftlang/swift-cmark) | Markdown → HTML | Already in vtx. |
| [SwiftTreeSitter](https://github.com/ChimeHQ/SwiftTreeSitter) + grammar packages | highlighting, folding, outline | C code, +1–3 MB. Standard choice for Swift editors. tree-sitter-yaml is pinned to 0.7.0: from 0.7.1 its manifest leaves out the external scanner when built as a dependency. |
| tree-sitter-python, tree-sitter-javascript, tree-sitter-swift | Python, JavaScript, Swift highlighting (ADR 0031) | Python pinned to 0.23.6 and JavaScript to 0.23.1 (later manifests drop the scanner, as YAML's do); Swift pinned to the `0.7.4-with-generated-files` tag, whose 22 MB `parser.c` slows a clean build. |
| [Yams](https://github.com/jpsim/Yams) | YAML validation and outlines | libyaml (C). Used to check and read YAML, never to write it. MeridianFormats only. |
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
   is run directly.) A launch by such a URL presents no window: every
   scene declares `handlesExternalEvents(matching: [])`, so SwiftUI skips
   its launch window for a URL no scene claims. The menu bar
   (`MeridianMenus`) therefore lends `AppModel` its `openWindow` too, and
   that opens the first project window.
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
