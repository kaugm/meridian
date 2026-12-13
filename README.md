# Meridian

A native macOS workspace for infrastructure repositories: a file tree, an
editor for YAML, JSON and HCL, an embedded terminal, Git, OpenTofu and AWS
profiles, in one window per project. Built with SwiftUI and AppKit; no
Electron.

Meridian is being built in phases (`docs/phases/`). Right now (Phases 03
and 05) a project window has its final shape: a sidebar with Files, Git,
Tofu and AWS modes, an editor area, a terminal panel, a toolbar and the
full menu bar. The Files mode, the plain-text editor and the terminal
work: a fast file tree with filter, favorites and file operations; editor
tabs with saving, crash recovery and outside-change detection; and
terminal tabs running your own shell. Syntax highlighting comes in Phase
04. Git, Tofu and AWS are placeholders until their phases; menu items for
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

When the last window closes, Meridian keeps running; clicking the Dock icon
shows the welcome window.

## Files

The Files sidebar shows the project as a tree that loads each folder when
you expand it, so even a 10k-file repository opens instantly. It follows
the disk: files created, renamed or deleted elsewhere (a terminal, git)
appear within about 200 ms, keeping what you had expanded.

- **Ignored and hidden files**: inside a git repository, git-ignored files
  are hidden, as are `.terraform`, `node_modules` and anything in
  `.meridian.toml`'s `[files] exclude`. View › Show Ignored Files shows them
  dimmed; View › Show Hidden Files (⇧⌘.) shows dotfiles. Both are
  remembered per project, and also sit in the sidebar's footer.
- **Filter** (⇧⌘O): type part of a name; letters only need to appear in
  order (`vlyml` finds `values.yaml`). It searches the whole project, not
  just the open folders, and shows matches with their folders. Esc clears it.
- **Favorites**: right-click › Add to Favorites. Favorites sit above the
  tree; drag to reorder, click to reveal in the tree.
- **Context menu**: Open, Open in Preview, Reveal in Finder, Copy Path, Copy
  Relative Path, New File…, New Folder…, Rename…, Move to Trash…. New,
  rename and trash can be undone with ⌘Z.
- **Preview**: clicking a file shows it in an italic *preview tab*, which
  the next click replaces; double-click, Return, or editing it keeps it
  open. Binary files offer Open with Default App.

| In the tree | |
|---|---|
| ↑ ↓ | Move the selection (previews files) |
| → ← | Expand / collapse a folder (← on a file goes to its folder) |
| Return or ⌘↓ | Open the file, or toggle the folder |
| ⌘↑ | Select the parent folder |
| Space | Quick Look |

## Editor

A native macOS text editor (TextKit 2): undo, find and replace, input
methods, Services, spelling-free typing and the standard Mac key bindings
all work as in TextEdit. Smart quotes, dashes and other substitutions are
off.

- **Tabs**: a dot marks unsaved changes. Drag tabs to reorder them; ⇧⌘[ and
  ⇧⌘] move between them, ⌘W closes one, ⇧⌘T reopens the last closed tab.
- **Saving** is atomic and keeps the file's encoding (UTF-8, UTF-16 or
  Windows-1252, with or without a byte-order mark), line endings (LF, CRLF
  or CR) and permissions. The status strip under the editor shows line and
  column, selection, language, indentation, encoding and line endings; the
  last three are menus that change the current file.
- **Outside changes**: when a file changes on disk (git checkout, a
  formatter, another editor), an open tab without unsaved changes reloads
  by itself. With unsaved changes, a banner offers *Keep Mine* or *Reload*
  (*Compare* arrives with the diff view in Phase 06).
- **Nothing is lost**: unsaved text is copied to
  `~/Library/Application Support/Meridian/recovery/` a moment after you
  stop typing. If Meridian crashes or is killed, reopening the project
  offers to restore it. Closing a tab, a window or the app with unsaved
  changes asks first.
- **Editing**: Return keeps the indentation (one level more after `:`,
  `{`, `[` or `(`), Tab inserts spaces or a tab per Settings › Editor (the
  status strip overrides it per file), ⌘] and ⌘[ shift lines right and
  left, ⌘/ toggles line comments in the file's language.
- **Large files**: files over 8 MB open in large-file mode (no wrapping or
  current-line highlight; undoing back to the saved text doesn't clear the
  dot, only saving does). Files over 128 MB open in their default app.

## Terminal

The bottom panel (⌘J, or ⌃` to jump into it and back) holds terminal tabs
running your login shell in the project folder: zsh, bash or fish, or the
shell set in Settings › Terminal, with your own startup files, prompt and
`PATH`. Colors come from Terminal.app's default profile and follow light
and dark mode; the font is set in Settings › Terminal.

- **Tabs**: ⌘T opens one; the title follows `cd` (or shows the running
  program, like `vim` or `tofu`). Double-click a tab to rename it. With the
  terminal focused, ⌘W closes the tab and ⇧⌘[ / ⇧⌘] switch tabs. ⌘K clears
  the screen and scrollback.
- **Open in Terminal Here** in the Files sidebar's context menu opens a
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
  asks first. When a shell exits, its tab stays with the exit status.

## Shortcuts

| | |
|---|---|
| ⌘1 ⌘2 ⌘3 ⌘4 | Sidebar: Files, Git, Tofu, AWS |
| ⌃⌘S | Show or hide the sidebar |
| ⌘J | Show or hide the bottom panel |
| ⌃` | Toggle the terminal (show and focus, or back to the editor) |
| ⌘T | New terminal tab |
| ⌘K | Clear the terminal |
| ⇧⌘O | Filter files |
| ⇧⌘. | Show or hide hidden files |
| ⌘S ⇧⌘S ⌥⌘S | Save, Save As, Save All |
| ⌘W ⇧⌘W | Close tab, close window |
| ⇧⌘T | Reopen closed tab |
| ⇧⌘[ ⇧⌘] | Previous / next tab |
| ⌘F ⌥⌘F | Find, Find and Replace |
| ⌘G ⇧⌘G ⌘E | Find next / previous, use selection for find |
| ⌘L | Go to line (`12` or `12:5`) |
| ⌘/ | Toggle comment |
| ⌘] ⌘[ | Shift lines right / left |
| ⌘, | Settings |

Shortcuts already reserved for later phases appear in the menus: ⌘' and ⇧⌘' (next/previous problem), ⌥⌘C (commit), ⌥⌘X (pull),
⌥⌘V (validate), ⌥⌘P (plan) and ⌥⌘A (switch AWS profile). Control and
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
