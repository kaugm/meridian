# Meridian

A native macOS workspace for infrastructure repositories: a file tree, an
editor for YAML, JSON and HCL, an embedded terminal, Git, OpenTofu and AWS
profiles, in one window per project. Built with SwiftUI and AppKit; no
Electron.

Meridian is being built in phases (`docs/phases/`). Right now (Phase 01) a
project window has its final shape: a sidebar with Files, Git, Tofu and AWS
modes, an editor area, a collapsible bottom panel, a toolbar and the full
menu bar. The modes, editor and terminal are placeholders until their
phases; menu items for later phases are shown but disabled. Layout is
remembered per project, a project's `.meridian.toml` is read, and Settings
(⌘,) has General, Editor, Terminal and Tools tabs.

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

## Shortcuts

| | |
|---|---|
| ⌘1 ⌘2 ⌘3 ⌘4 | Sidebar: Files, Git, Tofu, AWS |
| ⌃⌘S | Show or hide the sidebar |
| ⌘J | Show or hide the bottom panel |
| ⌘, | Settings |

Shortcuts already reserved for later phases appear in the menus: ⌘S and ⌥⌘S
(save, save all), ⌘/ (toggle comment), ⇧⌘. (hidden files), ⌘L (go to
line), ⌘' and ⇧⌘' (next/previous problem), ⌥⌘C (commit), ⌥⌘X (pull),
⌥⌘V (validate), ⌥⌘P (plan) and ⌥⌘A (switch AWS profile). Control and
Option combinations, and ⌘K, are left to the embedded terminal.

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
exclude = ["node_modules", ".terraform"]  # hidden from the file tree (Phase 02)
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
```

See `CLAUDE.md` for conventions and `docs/` for requirements, architecture
and the phase plan.
