# Meridian

A native macOS workspace for infrastructure repositories: a file tree, an
editor for YAML, JSON and HCL, an embedded terminal, Git, OpenTofu and AWS
profiles, in one window per project. Built with SwiftUI and AppKit; no
Electron.

Meridian is being built in phases (`docs/phases/`). Right now (Phase 00) it
opens a placeholder window per project folder, with the `mrd` launcher,
Open Folder, Open Recent and a welcome window.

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

## Development

```sh
swift build     # debug build
./test.sh       # run the tests
```

See `CLAUDE.md` for conventions and `docs/` for requirements, architecture
and the phase plan.
