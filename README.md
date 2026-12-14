# Meridian

A native macOS workspace for infrastructure repositories: a file tree, an
editor for YAML, JSON and HCL, an embedded terminal, Git, OpenTofu and AWS
profiles, in one window per project. Built with SwiftUI and AppKit; no
Electron.

Meridian is being built in phases (`docs/phases/`). Right now (Phases 03
and 05) a project window has its final shape: an editor with its tabs in
the title bar, one side pane on the right (the Files, Git and Tofu modes
or the terminal), a status bar, and the menu bar. The Files mode, the editor and the terminal
work: a fast file tree with filter, favorites and file operations; editor
tabs with syntax highlighting, saving, crash recovery and outside-change
detection; and terminal tabs running your own shell. Folding, breadcrumbs
and the Markdown preview (the rest of Phase 04) are still to come. Git
has its Source Control pane (changes, staging, commit, inline diff,
history, branches, and fetch/pull/push with progress) and status bar
popups for branches and sync; Tofu and AWS are placeholders until their phases; actions for
later phases are shown but disabled. Layout is remembered per project, a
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
pane on the right, split by a thin line you can drag to resize. The side
pane shows the current mode (Files, Git or Tofu) or the terminal,
whichever you chose last, at its full height. Its width and what it shows
are remembered per project.

The title bar holds the editor's tabs over the editor, each the file's
type icon and name with the selected one on a light wash, and the search
glass at its right end (see Search). Over the side pane it holds the
pane's switcher: the Explorer (the file tree), Source Control while the
Git pane shows, an OpenTofu tab in projects with `.tf` or `.tofu` files (showing the viewed
workspace in orange, e.g. *OpenTofu · staging*, while the window views
one), and the terminal's tab, named after its folder in full unless the
row runs out of room; the one showing sits on a light wash. Click
another to switch. The Explorer's tree starts with the folder you opened,
and the row under the pointer is lightly highlighted across the pane's
full width. While the search field is open, the editor's tabs shrink to
their file icons (hover for the name) and the field fills the rest of the
title bar. New files and folders come from the File menu or the
tree's context menu, new terminal tabs from ⌘T or the terminal tab's
menu. The panel button at the pane's top right (⌃⌘S) hides
the whole pane; while it is hidden the button sits at the title bar's
right end and brings back what the pane last showed. A faint line runs
under the editor's tabs and between the editor and the side pane.

The thin status bar along the bottom holds the window's status, laid out
like VS Code's, and has no mode icons. On the left: the Git branch, with
`*` when files changed, `+` when changes are staged and `!` for conflicts
(click it for a popup with the branch's upstream, last commit and change
counts, Show Source Control, Show History, Commit…, Switch Branch… (all
branches), New Branch…, and the recent branches to switch to, newest
first), how the branch stands against its upstream
(*↑ 2 ↓ 0*: commits to push and to pull, as of the last fetch; click it
for Sync, Pull, Push and Fetch, which run in the background with their
progress in the Git pane, or, for a
branch with no upstream, the cloud icon offers to publish it), and the project's error and warning counts
(always zero until YAML, JSON and OpenTofu checks arrive). On the right:
in projects with `.tf` or `.tofu` files the OpenTofu cube and workspace
(*default*, or the viewed workspace in orange), the AWS profile the
window uses, or *default* when none is chosen (both only report), then the caret position and the file's language
(in Ayu's orange), indentation, encoding and line endings, all in the same text size.
⌘1–⌘3 still toggle the three modes.
Above the editor's first line, in smaller, fainter text that scrolls
away with the code, are the file's
path within the project folder and who last edited the caret's line and when (from `git blame`, like VS Code; hover for
the commit's date, summary and hash; edited lines read *Not committed
yet*). Git and Tofu live in their panes: right-click a pane for its
actions (the menu bar has no Git, Tofu or AWS menu). If AWS credential
variables are set in Meridian's environment, the AWS profile in the
status bar shows an orange dot; hover it for the explanation.

## Files

The Files pane shows the project as a tree that loads each folder when
you expand it, so even a 10k-file repository opens instantly. It follows
the disk: files created, renamed or deleted elsewhere (a terminal, git)
appear within about 200 ms, keeping what you had expanded. Each file shows
an icon for its type and, at the right of its row, its size on disk.

- **Hidden and ignored files**: dotfiles always show (`.git` and
  `.DS_Store` never do). Inside a git repository, git-ignored files are
  hidden, as are `.terraform`, `node_modules` and anything in
  `.meridian.toml`'s `[files] exclude`; View › Show Ignored Files (also in
  the tree's context menu) shows them dimmed, remembered per project.
- **New File / New Folder**: the + at the right of the Explorer title, or
  ⌘N and ⇧⌘N; they go in the selected folder.
- **Search** (the magnifying glass at the right end of the title bar):
  one field with a *Files | Text* switch; Tab flips it and keeps what you
  typed. Esc or the x clears and closes it, bringing the tree back.
  - *Files* (⌘P): type part of a name; letters only need to appear in
    order (`vlyml` finds `values.yaml`). It searches the whole project, not
    just the open folders, and shows matches with their folders in the
    Files pane. ↓ moves into the results. Add any file extension to narrow
    it: `.tf` alone shows every `.tf` file, `vpc .tf .tfvars` only those
    types. Type searches also find git-ignored files such as
    `terraform.tfvars` (dimmed), but not ones inside ignored folders.
  - *Text* (⇧⌘F): lists the lines that contain the text, grouped by file,
    in the tree's place, with Match Case and Regular Expression toggles.
    Click a line to open the file there. `aws_vpc .tf` searches only `.tf`
    files (a file type alone is searched as text). Files over 2 MB and binary files
    are skipped; the list stops at 1,000 matches.
- **Favorites**: right-click › Add to Favorites. Favorites sit above the
  tree; drag to reorder, click to reveal in the tree.
- **Context menu**: Open, Open in Preview, Reveal in Finder, Copy Path, Copy
  Relative Path, New File… (⌘N), New Folder… (⇧⌘N), Rename… (⌘R), Move to
  Trash… (⌘⌫ in the tree). New files and folders go in the selected
  folder, or the selected file's folder. New, rename and trash can be
  undone with ⌘Z. The pane has no buttons: everything is a shortcut or in
  this menu.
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
  files), Markdown, Dockerfiles and TOML, in GitHub's light theme colors
  (its dark theme in dark mode). Files over 256 KB are colored a moment
  after they open; files over 8 MB stay plain.
- **Tabs**: a dot marks unsaved changes. Drag tabs to reorder them; ⇧⌘[ and
  ⇧⌘] move between them, ⌘W closes one, ⇧⌘T reopens the last closed tab.
  The open tabs and the selected one are remembered per project and come
  back the next time you open it.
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
- **Large files**: files over 8 MB open in large-file mode (no wrapping,
  syntax highlighting or current-line highlight; undoing back to the saved text doesn't clear the
  dot, only saving does). Files over 128 MB open in their default app.

## Terminal

The terminal fills the side pane (⌘J, or ⌃` to jump into it and back) and holds
terminal tabs running your login shell in the project folder: zsh, bash or
fish, or the shell set in Settings › Terminal, with your own startup
files, prompt and `PATH`. Colors are ayu's, like the rest of the window,
and follow light and dark mode (the cursor shape follows Terminal.app's
default profile); the font is set in Settings › Terminal. Its title row
shows the current tab with a ▾ (and "2/3" with several tabs) next to the
mode's name, and a new-tab button; there is no separate tab row. ⌘J hides
it; clicking the mode's name switches back.

- **Tabs**: ⌘T opens one; the title follows `cd` (or shows the running
  program, like `vim` or `tofu`). Click the current tab in the title row
  for a menu of all tabs, with Rename Tab, Close Tab and New Terminal Tab.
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
  the last tab hides the pane, and showing it again starts a new shell. A
  shell that fails before its first prompt keeps its tab with the exit
  status, as does a command Meridian ran for you (SSO login, `tofu init`).

## Git

The Source Control pane (⌘2, or *Show Source Control* in the branch
popup) works like VS Code's:

- **Branch line** at the top: the branch, *↑ ahead ↓ behind* and its
  upstream. Click it for the branch popup. Under it, *Changes*, *History*
  and *Branches* switch what the pane shows.
- **Commit box**: a summary (counted to 50 characters, orange past it), an
  optional description with a guide at column 72, *Amend* (loads the last
  commit's message) and *Commit* (⌘↩, or Return in the summary). Commit
  needs a summary and staged changes. Hooks run; if one fails, its output
  shows at the top of the pane.
- **Changes** in sections: Merge Conflicts, Staged Changes, Changes and
  Untracked. Each file shows its status as a coloured letter (M modified,
  A added, D deleted, R renamed, U untracked, ! conflicted). Hover a row
  for Open File, Discard and Stage (or Unstage), or a section header for
  Stage All, Unstage All and Discard All. Right-click for the same and
  Open Diff and Reveal in Finder. ⌘-click and ⇧-click select several
  files; actions apply to the selection.
- **Keyboard**: with the list focused, ↑ ↓ move (and show the diff), Space
  stages or unstages, Return shows the diff, ⌫ discards.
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

- **History**: the branch's commits, newest first, 200 at a time as you
  scroll (a 100k-commit history opens at once). Filter by *Message*,
  *Author* or *Path*; *Show File History* in the editor's context menu (or
  the pane's) filters to the open file. After a fetch, *Incoming* (to
  pull) and *Outgoing* (to push) commits are listed above the log. Click a
  commit (or use ↑ ↓) for its detail in place of the editor: message,
  hash (with Copy), author, committer, parents (click to open) and the
  changed files; click a file for its diff against the first parent, Esc
  to go back. Right-click a commit to copy its hash, start a branch there
  or show that author's commits.
- **Branches**: local branches (the current one checked, with upstream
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

## Shortcuts

| | |
|---|---|
| ⌘1 ⌘2 ⌘3 | Side pane: Files, Git, Tofu (again to hide) |
| ⌃⌘S | Show or hide the side pane |
| ⌘J | Show or hide the terminal |
| ⌃` | Toggle the terminal (show and focus, or back to the editor) |
| ⌘T | New terminal tab |
| ⌘K | Clear the terminal |
| ⌘P | Search files by name |
| ⇧⌘F | Search text in files |
| ⌘N ⇧⌘N | New file, new folder (in the selected folder) |
| ⌘R | Rename the selected file or folder |
| ⌘S ⇧⌘S ⌥⌘S | Save, Save As, Save All |
| ⌘W ⇧⌘W | Close tab, close window |
| ⇧⌘T | Reopen closed tab |
| ⇧⌘[ ⇧⌘] | Previous / next tab |
| ⌘F ⌥⌘F | Find, Find and Replace |
| ⌘G ⇧⌘G ⌘E | Find next / previous, use selection for find |
| ⌘L | Go to line (`12` or `12:5`) |
| ⌘/ | Toggle comment |
| ⌘↩ | Commit (in the Source Control pane) |
| ⌥⌘↓ ⌥⌘↑ | Next / previous change in a diff |
| ⌘] ⌘[ | Shift lines right / left |
| ⌘, | Settings |

Shortcuts already reserved for later phases: ⌘' and ⇧⌘' (next/previous
problem, in the Go menu), ⌥⌘C (Commit…, focuses the message) and ⌥⌘X
(pull) are listed in the Git pane's context menu, ⌥⌘V (validate) and ⌥⌘P (plan) in the Tofu pane's, and ⌥⌘A
(switch AWS profile), which Phase 09 places. Control and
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
roots = ["envs/prod", "envs/staging"]     # root modules (used from Phase 10)

[files]
exclude = ["dist", "*.tfstate.backup"]    # hidden from the file tree, like git-ignored files
```

If the file has an error, a banner names the line and the window carries on
without it; unknown keys get a warning. The file is read again when
Meridian becomes the active app, or with File › Reload Project
Configuration. A profile you pick in Meridian (Phase 09) wins over the
file's default and is remembered per project, along with the layout, in
`~/Library/Application Support/Meridian/projects/`.

## Tools

Meridian runs `git`, `tofu` and `aws` as subprocesses. It finds them on your
login shell's `PATH` (and on the `PATH` of the shell that ran `mrd`), so it
works the same when opened from Finder or the Dock. Settings › Tools shows
what was found, checks versions, and lets you set an explicit path per
tool. AWS profiles and tofu workspaces chosen in Meridian apply only to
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
```

See `CLAUDE.md` for conventions and `docs/` for requirements, architecture
and the phase plan.

## Credits

The color scheme and syntax colors are [ayu](https://github.com/ayu-theme/vscode-ayu)
(Ayu Light and Ayu Dark; MIT license, see `Resources/Themes/ayu-LICENSE`).

File type icons are from the [Material Icon Theme](https://github.com/material-extensions/vscode-material-icon-theme)
(MIT license, see `Resources/FileIcons/LICENSE`).
