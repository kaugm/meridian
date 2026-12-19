# Meridian

A native macOS workspace for infrastructure repositories: a file tree, an
editor for YAML, JSON and HCL (and the Python, JavaScript and Swift beside
them), an embedded terminal, Git, OpenTofu and AWS
profiles, in one window per project. Built with SwiftUI and AppKit; no
Electron.

Meridian is being built in phases (`docs/phases/`). Right now (Phases 03
and 05) a project window has its final shape: an editor with its tabs
under an empty title bar, one side pane on the right (the Files, Git and Tofu modes
or the terminal), a status bar, and the menu bar. The Files mode, the editor and the terminal
work: a fast file tree with filter, favorites and file operations; editor
tabs with syntax highlighting, saving, crash recovery and outside-change
detection; and terminal tabs running your own shell. Folding, breadcrumbs
and the Markdown preview (the rest of Phase 04) are still to come. Git
has its Source Control pane (changes, staging, commit, inline diff,
history, branches, and fetch/pull/push with progress) and status bar
popups for branches and sync. OpenTofu has its pane: root modules,
workspaces (view in this window or switch the folder), `tofu init`, the
resources and outputs, a resource inspector with sensitive values
masked, `tofu validate` problems in the editor, `tofu fmt`, and
plans in a structured view (never apply), and the AWS profile those
commands use, switched under the workspace. Actions for later phases are
shown but disabled. Layout is remembered per project, a
project's `.meridian.toml` is read, and Settings (⌘,) has General, Editor,
Terminal and Tools tabs.

## Install

Requires macOS 26+ and the Swift 6.2 toolchain (the Command Line Tools are
enough; Xcode is not needed).

```sh
./build-app.sh            # -> build/Meridian.app
./build-app.sh --install  # also copies to /Applications and links ~/.local/bin/mrd
```

Make sure `~/.local/bin` is on your `PATH` to use `mrd`.

## `mrd`

```sh
mrd                    # open the current directory
mrd ~/projects/infra   # open a folder
mrd -n .               # open another window even if the folder is already open
mrd --version
```

Each folder gets one window: running `mrd` again for the same folder (by any
path, including symlinks) brings its window to the front. `mrd` passes your
shell's `PATH` to the app, so tools found in your terminal are found by
Meridian too.

## Opening projects

| | |
|---|---|
| ⌘O | Open Folder… |
| File › Open Recent | Recently opened folders |
| ⇧⌘1 | Welcome window |
| Drop a folder on the Dock icon | Open it |

Launching Meridian with nothing to open reopens the folder you opened
most recently (windows macOS restores come first). When the last window
closes, Meridian keeps running; clicking the Dock icon reopens that folder
too. The welcome window shows when there is no folder to reopen.

## Window

The window is one flat surface: the editor on the left and a single side
pane on the right, on the same background, split by a thin line you can
drag to resize. The side pane shows the current mode (Files, Git or Tofu)
at the top and, always, the terminal under it, split by another thin line
you can drag. Its width, split and view are remembered per project.

Settings › General › Theme picks Light (Ayu Light, the default) or Dark
(Ayu Dark on a darker background) for every window, whatever the system's appearance; the switch
applies at once, editor, terminal and popups included.

The title bar is empty. The row under it spans the window and holds the
editor's tabs, each the
file's type icon, name and close button, with the focused one underlined
in orange. At its right end is a + that makes a
new file (⌘N).
The side pane starts under it with its own title: the showing view's name
and a caret (EXPLORER ▾, GIT ▾, OPENTOFU ▾). Click it for a menu of the
three views. While the window views an OpenTofu workspace, its name shows
beside OPENTOFU in orange. The terminal under it has a title of its own,
TERMINAL. The Explorer's tree lists the files and folders of the folder you
opened, and the row under the pointer is lightly highlighted. New files come from the
new file button, the File menu or the tree's context menu, new folders
from the menus, new terminal tabs from ⌘T.

The status bar along the bottom holds the window's status, laid out
like VS Code's, and has no mode icons. On the left, always shown: the Git
branch (*null* in a folder that isn't a repository yet; click it to
initialize one), with
`*` when files changed, `+` when changes are staged and `!` for conflicts
(click it for a popup with the branch's upstream, last commit and change
counts, Show Source Control, Show History, Commit…, Switch Branch… (all
branches), New Branch…, and the recent branches to switch to, newest
first), how the branch stands against its upstream
(*↑ 2 ↓ 0*: commits to push and to pull, as of the last fetch; click it
for Sync, Pull, Push and Fetch, which run in the background with their
progress in the Git pane, or, for a
branch with no upstream, the cloud icon offers to publish it), and the
focused file's error and warning counts: Meridian's own YAML and JSON
check, the linters and syntax checks, and the last `tofu validate` (click
them for the Problems list, where each row jumps to its place, or, with
none, to see what checked the file). On the right: in a YAML file with several documents, the document the caret is in
(*Deployment/api*; click it to jump to another), the caret position as line:column (*24:12*; click it,
or press ⌘L, to type `:line:column` and press Return to jump there) and the file's language
(in Ayu's orange), indentation, encoding and line endings, all in the same text size.
Last, always shown, is a small icon whose right part is filled while the
side pane shows; click it to hide or show the pane (⌃⌘S).
There is no OpenTofu or AWS item: the pane's OpenTofu tab appears once
`tofu init` has run in the project (a `.terraform` folder or
`.terraform.lock.hcl`).
⌘1–⌘4 go to the Explorer, Git, OpenTofu and the terminal, with the
keyboard; so do `:tree`, `:git`, `:tofu` and `:term` in the Power Menu.
Above the editor's first line, in smaller, fainter text that scrolls
away with the code, is the file's path within the project folder. Git
and Tofu live in their panes: right-click a pane for its
actions (the menu bar has no Git, Tofu or AWS menu).

## Files

The Files pane shows the project as a tree that loads each folder when
you expand it, so even a 10k-file repository opens instantly. It follows
the disk: files created, renamed or deleted elsewhere (a terminal, git)
appear within about 200 ms, keeping what you had expanded. Rows are plain
names: folders have a chevron and a folder icon, files no icon, and faint
guide lines mark each level. Names are muted except the selected row's
(the file in the focused tab). At the right of a file's row are its size
on disk and its git status letter (M, A, U, D) in dim grey; a folder with
changes inside shows a dot.

- **Hidden and ignored files**: dotfiles always show (`.git` and
  `.DS_Store` never do). Inside a git repository, files git ignores one
  by one (`.terraform.lock.hcl`, `*.tfvars`, `.env`) show dimmed;
  git-ignored folders are hidden, as are `.terraform`, `node_modules` and
  anything in `.meridian.toml`'s `[files] exclude`. View › Show Ignored
  Files (also in the tree's context menu) shows those too, dimmed,
  remembered per project.
- **New File / New Folder**: the + at the right of the Explorer title, or
  ⌘N and ⇧⌘N; they go in the selected folder.
- **Power Menu** (⇧⌘P): a popup in the middle of the window with one line
  to type on. It always opens empty, listing the prefixes; the first
  character picks what it does. A shortcut for one mode (⌘P, ⌥⌘F) opens
  it empty too, with that prefix's row chosen: Return fills it in. The status line at its foot shows the mode, what was found and
  what the keys do.

  | Prefix | Does | Example |
  |---|---|---|
  | (none) | Search text in files (⌘F, ⇧⌘F) | `aws_vpc .tf` |
  | `@` | Find a file and open it in a tab (⌘P) | `@main.tf`, `@envs/prod/main` |
  | `/` | Search names, then text; `=>` replaces (⌥⌘F) | `/vpc`, `/authToken => sessionToken` |
  | `:` | Go to a view, or a line in the open file | `:tree`, `:term`, `:git`, `:tofu`, `:42:7` |
  | `>` | Run a command | `> new folder` |
  | `#` | Git: a command, or commits by message or hash | `# add .`, `#fix the vpc`, `#3c176bf` |
  | `%` | OpenTofu: a command, or resources and outputs in the state | `% plan`, `%aws_vpc.main`, `%output.vpc_id` |
  | `$` | Run a command in the terminal | `$ make lint` |
  | `~` | Settings | `~ wrap` |

  ↑ and ↓ (or ⌃P and ⌃N) choose a row, Return runs or opens it, ⌥Return
  copies its path, hash, address or value, Tab fills in an example, Esc or
  a click outside closes. Start with a space to search text that begins
  with a prefix character (` #include`). Nothing typed is kept for
  the next time.
  - *Find File* (`@`, ⌘P): every file in the project, narrowed as you type
    a name, a path or a type (`@.tf`), matched as in `/` below. Return
    opens the chosen file in a tab and selects it in the tree.
  - *Search* (`/`): files whose names match, then lines that contain
    the text. Letters of a name only need to appear in order (`vlyml`
    finds `values.yaml`). With a `/` in it, the whole path is matched
    (`/envs/prod/main`). It searches the whole project, not just the open
    folders. Add any file extension to narrow it: `/.tf` alone shows every
    `.tf` file, `/vpc .tf .tfvars` only those types. Searches also find
    git-ignored files such as `terraform.tfvars`, but not ones inside
    ignored folders.
  - *Replace* (`/old => new`, ⌥⌘F): each line shows its match struck
    through and the replacement after it. Return replaces the chosen line
    and moves to the next, ⇧Return replaces in its whole file and ⌥Return
    everywhere, after asking y or n. The arrow needs a space on each side;
    write `\=>` to search for one. With Regular Expression on, `$1` inserts
    a capture group. Files open in tabs change in the editor, unsaved and
    undoable; other files are written straight away.
  - *Text* (no prefix): the lines that contain the text. Match Case
    (⌥⌘C) and Regular Expression (⌥⌘R) are at the line's end, here and in
    `/`. `aws_vpc .tf` searches only `.tf` files (a file type alone is
    searched as text). Files over 2 MB and binary files are skipped; the
    list stops at 1,000 matches. A plain-text search also becomes the find
    string, so ⌘G / ⇧⌘G step through it in the open file.
  - *Commands* (`>`): every menu action that can run now, matched by
    words in any order. Toggles show a checkmark.
  - *Git* (`#`): `add .` stages everything, `commit -m message` commits
    what is staged (quotes optional), and `fetch`, `pull`, `push` run with
    their progress in Source Control. Other text finds commits whose
    message contains it or whose hash starts with it, on every branch, tag
    and remote, newest first (View › Search Commits); Return shows one. Or
    run it as a git command in a new terminal tab.
  - *Terminal* (`$`): types the command into the terminal tab at its
    prompt (or a new one) and shows the terminal.
  - *OpenTofu* (`%`, View › Search OpenTofu State): `plan`, `validate`,
    `fmt` and `init` open the OpenTofu pane's own views; other tofu
    commands run in a terminal tab in the root's folder. Anything that
    isn't a tofu command searches the resources and outputs in the state of
    every root module, each in its current workspace; words match the address
    or type (`aws_subnet private`), `attr=value` an attribute
    (`tags.env=prod`), and `%output.` lists every output. Sensitive
    values never show. Return inspects a resource, or shows the output in
    the OpenTofu view.
  - Meridian never runs or types `tofu apply` or `destroy`, from `%` or
    from `$`.
- **Favorites**: right-click › Add to Favorites. Favorites sit above the
  tree; drag to reorder, click to reveal in the tree.
- **Context menu**: Open, Open in Preview, Reveal in Finder, Copy Path, Copy
  Relative Path, New File… (⌘N), New Folder… (⇧⌘N), Rename… (⌘R), Move to
  Trash… (⌘⌫ in the tree). New files and folders go in the selected
  folder, or the selected file's folder. New, rename and trash can be
  undone with ⌘Z.
- **Explorer menu**: the menu icon at the right of the EXPLORER title holds
  New File and New Folder (in the selected folder, or the root when
  nothing is selected), Refresh, Collapse All and Reveal in Finder.
  Right-click the title to create a file or folder in the project root.
- **Sticky folders**: as you scroll, the open folders that hold the rows
  at the top stay pinned above them, outermost first, so you can see
  where you are. Click one to scroll back to it; its chevron collapses
  it.
- **Preview**: clicking a file shows it in an italic *preview tab*, which
  the next click replaces; double-click, Return, or editing it keeps it
  open. Binary files offer Open with Default App.

| In the tree | |
|---|---|
| ↑ ↓ | Move the selection (previews files) |
| → ← | Expand / collapse a folder (← on a file goes to its folder) |
| Return or ⌘↓ | Open the file, or toggle the folder |
| ⌘↑ | Select the parent folder |
| ⌘⌫ | Move to Trash (asks first) |
| Space | Quick Look |

## Editor

A native macOS text editor (TextKit 2): undo, find and replace, input
methods, Services, spelling-free typing and the standard Mac key bindings
all work as in TextEdit. Smart quotes, dashes and other substitutions are
off.

- **Syntax highlighting** for YAML, JSON (and `.tfstate`), HCL (`.tf`,
  `.tfvars`, `.hcl`), shell scripts (by extension or `#!` line, and `.env`
  files), Markdown, Dockerfiles, TOML, Python (`.py`, or a `#!` line
  naming python), JavaScript (`.js`, `.mjs`, `.cjs`, `.jsx`, or a `#!`
  line naming node) and Swift, in ayu's colors with the Light
  theme and a muted, warm palette (Ember) with the Dark theme. Files over 256 KB are colored a moment
  after they open; files over 8 MB stay plain.
- **Tabs**: a colored dot in place of the close button marks unsaved
  changes. Drag tabs to reorder them; ⇧⌘[ and ⇧⌘] move between them, ⌘W
  closes one, ⇧⌘T reopens the last closed tab. The open tabs and the
  selected one are remembered per project and come back the next time
  you open it.
- **Saving** is atomic and keeps the file's encoding (UTF-8, UTF-16 or
  Windows-1252, with or without a byte-order mark), line endings (LF, CRLF
  or CR) and permissions. The status bar shows line and
  column, selection, language, indentation, encoding and line endings; the
  last three are menus that change the current file.
- **Outside changes**: when a file changes on disk (git checkout, a
  formatter, another editor), an open tab without unsaved changes reloads
  by itself. With unsaved changes, a banner offers *Keep Mine*, *Reload*
  or *Compare*, which shows how your text differs from the file on disk.
- **Git markers**: in a repository, the gutter marks lines added (green),
  changed (blue) or deleted below (red) since the last commit, as of the
  last save; hover a marker for what it means.
- **Nothing is lost**: unsaved text is copied to
  `~/Library/Application Support/Meridian/recovery/` a moment after you
  stop typing. If Meridian crashes or is killed, reopening the project
  offers to restore it. Closing a tab, a window or the app with unsaved
  changes asks first.
- **Editing**: Return keeps the indentation (one level more after `:`,
  `{`, `[` or `(`), Tab inserts spaces or a tab per Settings › Editor (the
  status bar overrides it per file), ⌘] and ⌘[ shift lines right and
  left, ⌘/ toggles line comments in the file's language.
- **YAML and JSON** (`.yaml`, `.yml`, `.json`, `.tfstate`): checked as you
  type, a moment after you stop. Errors and warnings get a red or yellow
  line number and a squiggle, and the status bar's counts list them (with
  line and column, and a click jumps there). JSON is checked strictly
  (RFC 8259, with messages such as *Expected ',' or '}' after property
  value* and duplicate-key warnings); YAML through libyaml, including
  every document of a `---` stream, duplicate keys and tab indentation.
  The **Format** menu (and the editor's context menu) has *Validate*,
  *Format Document* (⇧⌘I: JSON pretty-printed, YAML re-indented, at the
  file's indentation), *Minify JSON*, *Re-indent YAML* and *Inspect
  JSON*. Formatting only changes whitespace: JSON keeps its key order and
  number spelling, YAML its comments, anchors, quoting and block scalars,
  and it is one undo step. Text that doesn't parse isn't formatted.
- **Linters**: if they are installed, open files are checked by
  [ruff](https://docs.astral.sh/ruff/) (Python),
  [ESLint](https://eslint.org) (JavaScript),
  [yamllint](https://yamllint.readthedocs.io) (YAML),
  [SwiftLint](https://github.com/realm/SwiftLint) (Swift) and
  [TFLint](https://github.com/terraform-linters/tflint) (`.tf`, `.tofu`).
  Their problems get the same squiggles, line-number colors and Problems
  list as YAML and JSON errors, with the rule in brackets. All but TFLint
  check your unsaved text a moment after you stop typing; TFLint reads
  the saved module, so it runs when a file opens or is saved. Files over
  256 KB are linted only when opened and saved, and files over 1 MB not
  at all (yamllint needs half a minute for 5 MB). Each uses
  the project's own configuration (`pyproject.toml`, `eslint.config.js`,
  `.yamllint`, `.swiftlint.yml`, `.tflint.hcl`), and a copy installed in
  the project (`node_modules/.bin`, `.venv/bin`) is used before one on
  your `PATH`. A linter that isn't installed is skipped; one that can't
  run (no ESLint config, say) shows nothing. SwiftLint works without
  Xcode: Meridian points it at the Command Line Tools. Turn each one off
  in Settings › Tools.
- **Syntax checks** by the languages' own tools cover what the linters
  don't: the Swift compiler's parser (SwiftLint only reports style), Bash
  for shell scripts (not zsh), and Node.js for JavaScript when ESLint
  isn't installed or has no config. They only parse, never run the file.
  JSX and TypeScript need ESLint.
- **Go to Key** (⇧⌘O): a popup listing every key path
  (`spec.template.spec.containers[0].image`) with its value; type to
  narrow it fuzzily, or start with `key:` to match key names only or
  `value:` to search values. ⌘' and ⇧⌘' step through the file's problems,
  then into other open files and those `tofu validate` found problems in.
- **JSON inspector**: JSON files of 8 MB and more open in an outline
  (expand and collapse, filter keys and values, Copy Path and Copy Value
  in its context menu) instead of the editor, with *Open as Text* up to
  128 MB. Format › Inspect JSON shows it for any JSON file; double-click
  a row to go to it in the editor.
- **Large files**: files over 8 MB open in large-file mode (no wrapping,
  syntax highlighting or current-line highlight; undoing back to the saved text doesn't clear the
  dot, only saving does). Files over 128 MB open in their default app.

## Terminal

The terminal is always under the view in the side pane (⌃` jumps into it and back) and holds
terminal tabs running your login shell in the project folder: zsh, bash or
fish, or the shell set in Settings › Terminal, with your own startup
files, prompt and `PATH`. Colors are ayu's, like the rest of the window,
and follow the theme in Settings › General (the cursor shape follows Terminal.app's
default profile); the font is set in Settings › Terminal. Under
its TERMINAL title there is no tab row or scroll bar, only the shell, with
the prompt your `.zshrc` sets (`PS1`). In zsh, fixed prompt colors such as
`%F{22}` show in the normal text color, as they ignore the theme; named ones
such as `%F{red}` stay.

- **Tabs**: ⌘T opens one; the title follows `cd` (or shows the running
  program, like `vim` or `tofu`). With several tabs, a small "2/3 ▾" at
  the right of the terminal's title opens a menu of all tabs, with Rename
  Tab, Close Tab and New Terminal Tab.
  With the
  terminal focused, ⌘W closes the tab and ⇧⌘[ / ⇧⌘] switch tabs. ⌘K clears
  the screen and scrollback.
- **Open in Terminal Here** in the Files pane's context menu opens a
  tab in that folder.
- **AWS profile**: a tab starts with the window's AWS profile set as
  `AWS_PROFILE` (credential variables removed). Meridian never changes a
  running shell: if the window's profile changes later, older tabs show
  *Started with …* and offer a new terminal with the new profile. The tofu
  workspace you view in Meridian is not passed to your shells.
- **Shell integration**: Meridian learns the working directory from a
  small script loaded through a side door (`ZDOTDIR` for zsh, `--rcfile`
  for bash, `XDG_DATA_DIRS` for fish). It never edits your dotfiles;
  `TERM_PROGRAM` is `Meridian`.
- Closing a tab, a window or the app while a program runs in a terminal
  asks first. When a shell exits (`exit`, ⌃D), its tab closes; closing
  the last tab starts a new shell in its place. A
  shell that fails before its first prompt keeps its tab with the exit
  status, as does a command Meridian ran for you (SSO login, `tofu init`).

## Git

The Source Control pane (⌘2, or *Show Source Control* in the branch
popup) is a page of text: the branch, then Staged Changes, Changes and
Recent Commits.

- **Branch** at the top: its name and how many commits it is ahead of (and
  behind) its upstream. Click it for a menu of branches to switch to, *All
  Branches…* and *New Branch…*.
- **Commit**: `c` in the pane, ⌥⌘C, or the ✓ that shows when you hover
  Staged Changes opens a popup: a summary (counted to 50 characters, orange past it), an
  optional description with a guide at column 72, *Amend* (loads the last
  commit's message) and *Commit* (⌘↩, or Return in the summary). Commit
  needs a summary and staged changes. Hooks run; if one fails, its output
  shows at the top of the pane.
- **Changes** in lists: Staged Changes and Changes (new files included),
  with Merge Conflicts above them when there are any. Each file shows its status as a coloured letter (M modified,
  A added, D deleted, R renamed, U untracked, ! conflicted) at the right.
  Hover a row
  for Open File, Discard and Stage (or Unstage), or a list's heading for
  Stage All, Unstage All and Discard All. Right-click for the same and
  Open Diff and Reveal in Finder. ⌘-click and ⇧-click select several
  files; actions apply to the selection.
- **Recent Commits**: the last 15, as `hash: subject`. Click one to review
  it: the files it changed are listed under it and its detail shows in
  place of the editor; click a file for its diff. Click the commit again
  to go back to its detail, then to close it.
- **Keyboard**: with the pane focused, `j` `k` (or ↑ ↓) move and show a
  file's diff, Return or `o` opens a file's diff or a commit, `s` stages,
  `u` unstages, Space does either, ⌫ discards, `c` commits.
- **Discarding** asks first. New files go to the Trash, not `rm`. Discard
  All asks you to type *discard*.
- **Diff**: clicking a file shows its diff in place of the editor, with old
  and new line numbers, `+` added, `−` removed and `~` modified lines (a
  blue bar, with the changed words highlighted), syntax colours, and the
  unchanged stretches between changes folded into one *⋯ N unchanged
  lines* row. Choose *Unstaged*, *Staged* or *vs HEAD* at the top; ⌥⌘↓ and
  ⌥⌘↑ jump between changes; Esc or a tab closes it.
- **No repository**: the pane offers *Initialize Repository…* (asks first).
- **Badges**: the Files tree colours changed files and shows their letter;
  folders with changes inside show a dot.

- **History**: *Show History* (the … on Recent Commits, the branch popup or
  the pane's context menu) lists all the branch's commits, newest first, 200 at a time as you
  scroll (a 100k-commit history opens at once). Filter by *Message*,
  *Author* or *Path*; *Show File History* in the editor's context menu (or
  the pane's) filters to the open file. After a fetch, *Incoming* (to
  pull) and *Outgoing* (to push) commits are listed above the log. Click a
  commit (or use ↑ ↓) for its detail in place of the editor: message,
  hash (with Copy), author, committer, parents (click to open) and the
  changed files; click a file for its diff against the first parent, Esc
  to go back. Right-click a commit to copy its hash, start a branch there
  or show that author's commits.
- **Branches**: *All Branches…* lists local branches (the current one checked, with upstream
  and ↑ ↓) and each remote's. Filter by name; double-click or Return
  switches (a remote branch is checked out as a local one). With changed
  files, switching asks: *Stash and Switch*, *Bring Changes*, or Cancel.
  Right-click for *New Branch from Here…*, *Set Upstream* (a matching
  remote branch, *Other…* or *Unset*), *Copy Name* and *Delete Branch…*.
  Deleting asks first; a branch with unmerged commits needs its name typed.
- **Fetch, Pull, Push**: from the sync popup or the pane's context menu.
  They run in the background with git's progress under the branch line
  and a cancel button; the first push of a branch publishes it and sets its
  upstream. Pull fast-forwards only, unless Settings › General › Git says
  rebase. When git needs a password, token or key passphrase it can't ask
  for there, the failure offers *Retry in Terminal*. If Meridian is in the
  background when one finishes or fails, a notification says so (Settings
  › General).

Right-click the pane for every Git action.

## OpenTofu

The OpenTofu view (⌘3, or the menu under the side pane's title) works in
projects with `.tf` or `.tofu` files. Meridian plans but never applies: it refuses
to run `tofu apply` or `tofu destroy` at all, and the hand-off from a plan
is a command you copy and run yourself.

- **Roots**: every folder that declares a backend, a provider or module
  calls, or has been initialized, is a root module; folders other roots
  only call as modules are not. With more than one, a *Root* line under
  the profile picks the root. `[tofu] roots` in `.meridian.toml` replaces
  the detection.
- **Workspaces**: the first line (`Workspace: default`) opens a menu. *View in This Window* reads another workspace through
  `TF_WORKSPACE` for Meridian's own commands only: the folder, its
  `.terraform/environment` and your terminals stay as they were, and the
  name turns orange (also in the OpenTofu tab).
  *Switch Folder's Workspace* runs `tofu workspace select` after asking,
  since every shell in the folder follows. *New Workspace…* creates one
  (the folder stays on its workspace) and views it; *Delete Workspace…*
  asks you to type the name and never forces.
- **AWS profile**: under the workspace, `AWS Profile: default` shows the
  profile Meridian's commands use (tofu, and new terminal tabs) and opens
  a menu of the profiles in `~/.aws/config` and `~/.aws/credentials`.
  A profile chosen there is remembered for the project, shows in orange
  and wins over `.meridian.toml`'s `[aws] profile`; *Use Project
  Default* goes back. Switching reloads the state with the new profile;
  running terminal tabs keep theirs and show *Started with …*.
- **tofu init**: when a root isn't initialized, a provider in the lock
  file or a module isn't installed, or tofu asks for init, a banner offers
  *Run tofu init…*, which asks, then runs it in a terminal tab.
- **Resources**: the pane reads `tofu show -json` (Cancel stops it) and
  lists the state as a tree like the Explorer's, under the number of
  managed resources. Click a caret (or double-click, or → and ←) to expand
  a module, or a resource for its id, main attributes and provider. To
  search, use the Power Menu's `%`. States are kept per root
  and workspace until the window closes; right-click › *Reload State*
  reads it again.
- **Outputs**: the root module's outputs as `name: value`; sensitive ones
  read *‹sensitive›*. Right-click one to copy its value.
- **Resource inspector**: selecting a resource shows it in the editor
  area: its attributes, dependencies and provider in the JSON inspector,
  and a link to its `resource` block. Sensitive values read
  *‹sensitive›* until you double-click one (or right-click › Reveal
  Value); searches never match them. The buttons copy the address or the
  `tofu state show` command, or run that command in a terminal tab.
- **Validate**: right-click the pane › *Validate*, or Format › Validate
  with a `.tf` file open, runs `tofu validate` in the root. Its errors and
  warnings mark the editor (gutter and underline), join the status bar's
  counts for the focused file, and are listed for the whole root in the
  Problems popup, where a row opens the file at the place. The pane shows *Valid* or the counts. Settings › General ›
  OpenTofu can validate after every save of a configuration file.
- **Format**: right-click the pane › *Format* runs `tofu fmt -recursive`
  in the root and the pane shows *✓ Formatted*. Unsaved changes to the
  root's files are saved first, and open files it rewrote are reloaded.
  Format › Format Document (⇧⌘I) runs a `.tf`, `.tofu` or
  `.tfvars` file through `tofu fmt` as one undoable edit, and a setting
  formats `.tf` files on save (off by default).
- **Plan**: *Plan…* opens a popup with the root, the window's workspace,
  *Refresh only*, *Destroy* (with a warning), `-target` addresses and the
  root's `.tfvars` files. It runs `tofu plan -out=… -input=false`, with
  tofu's coloured output streaming into the editor area; *Cancel Plan*
  stops it as Control-C would, and closing the view leaves it running (the
  pane shows the plan's progress and a notification says when it ends).
  The finished plan takes the output's place: a
  summary bar (`+3 ~2 ±1 −1`), changes grouped by module or by action with
  destroys and replacements tinted and listed first, outputs and drift in
  their own sections, and each change's attributes before → after, with
  *(known after apply)*, *forces replacement* and sensitive values masked
  until you click *Reveal*. *Save Plan…* copies the plan file out (the
  window's own copies are deleted when it closes); *Copy Apply Command*
  then copies `cd <root> && tofu apply <file>` for you to run.

## Shortcuts

| | |
|---|---|
| ⌘1 ⌘2 ⌘3 ⌘4 | Go to Files, Git, Tofu, the terminal |
| ⌃⌘S | Show or hide the side pane |
| ⌃` | Move focus to the terminal, or back to the editor |
| ⌘T | New terminal tab |
| ⌘K | Clear the terminal |
| ⌘F | Find: search text in files |
| ⌥⌘F | Search and replace text in files |
| ⇧⌘P | Power Menu |
| ⌘P | Find a file by name and open it (`@`) |
| `:` `/` | Power Menu on that prefix, from the file tree, Git page or state tree |
| ⇧⌘F | Search text in files |
| ⌘N ⇧⌘N | New file, new folder (in the selected folder) |
| ⌘R | Rename the selected file or folder |
| ⌘S ⇧⌘S ⌥⌘S | Save, Save As, Save All |
| ⌘W ⇧⌘W | Close tab, close window |
| ⇧⌘T | Reopen closed tab |
| ⇧⌘[ ⇧⌘] | Previous / next tab |
| ⌘G ⇧⌘G ⌘E | Find next / previous in the open file, use selection for find |
| ⌘L | Go to line (`12` or `12:5`) |
| ⇧⌘O | Go to key (YAML, JSON) |
| ⇧⌘I | Format document (YAML, JSON; `tofu fmt` for `.tf`) |
| ⌘' ⇧⌘' | Next / previous problem |
| ⌘/ | Toggle comment |
| ⌘↩ | Commit (in the Source Control pane) |
| ⌥⌘↓ ⌥⌘↑ | Next / previous change in a diff |
| ⌘] ⌘[ | Shift lines right / left |
| ⌘, | Settings |

Shortcuts already reserved for later phases: ⌥⌘C (Commit…, focuses the message) and ⌥⌘X
(pull) are listed in the Git pane's context menu, and ⌥⌘A
(switch AWS profile; for now switch it in the OpenTofu pane). Control and
Option combinations are left to the terminal, except ⌃` (which would only
send the same NUL as ⌃Space). Esc always goes to the program in the
terminal.

## Project configuration: `.meridian.toml`

An optional file at the project root, meant to be committed, with settings
the whole team shares. Every part is optional:

```toml
version = 1

[aws]
profile = "prod-admin"                    # default AWS profile for this project

[tofu]
roots = ["envs/prod", "envs/staging"]     # root modules, replacing automatic detection

[files]
exclude = ["dist", "*.tfstate.backup"]    # hidden from the file tree, like git-ignored files
```

If the file has an error, a banner names the line and the window carries on
without it; unknown keys get a warning. The file is read again when
Meridian becomes the active app, or with File › Reload Project
Configuration. A profile you pick in the OpenTofu pane wins over the
file's default and is remembered per project, along with the layout, in
`~/Library/Application Support/Meridian/projects/`.

## Tools

Meridian runs `git`, `tofu` and `aws` as subprocesses, and the linters
(`ruff`, `eslint`, `yamllint`, `swiftlint`, `tflint`) and syntax checks
(`swiftc`, `node`, `bash`) when they are
installed. It finds them on your
login shell's `PATH` (and on the `PATH` of the shell that ran `mrd`), so it
works the same when opened from Finder or the Dock. Settings › Tools shows
what was found, checks versions, and lets you set an explicit path per
tool and turn each linter on or off. AWS profiles and tofu workspaces chosen in Meridian apply only to
the commands Meridian runs, never to your other shells.

## Development

```sh
swift build     # debug build
./test.sh       # run the tests
./build-app.sh && build/Meridian.app/Contents/MacOS/Meridian --benchmark-file-tree /tmp/bench.json
                # file tree benchmark (ADR 0005): writes timings, then quits
build/Meridian.app/Contents/MacOS/Meridian --benchmark-editor /tmp/editor.json
                # editor checks (Phase 03): 5 MB typing, 50 MB file, disk changes, recovery
build/Meridian.app/Contents/MacOS/Meridian --benchmark-terminal /tmp/terminal.json
                # terminal checks (Phase 05): each shell, cd/title, vim, mouse, runInteractive
build/Meridian.app/Contents/MacOS/Meridian --benchmark-budgets /tmp/budgets.json
                # Phase 13: 5k-resource state, git status with 10k changes (docs/PERFORMANCE.md)
```

See `CLAUDE.md` for conventions and `docs/` for requirements, architecture
and the phase plan.

## Credits

The color scheme and the Light theme's syntax colors are ayu (MIT license, see
`Resources/Themes/ayu-LICENSE`): Ayu Light from
[ayu-theme/vscode-ayu](https://github.com/ayu-theme/vscode-ayu) and Ayu Dark
from [dempfi/ayu](https://github.com/dempfi/ayu).

File type icons are from the [Material Icon Theme](https://github.com/material-extensions/vscode-material-icon-theme)
(MIT license, see `Resources/FileIcons/LICENSE`).
