# Phase 00: Scaffold and launcher

**Goal:** a buildable SwiftPM project that produces `Meridian.app` and the
`mrd` CLI, where `mrd <path>` opens one window per project.

**Depends on:** none

## Scope

**In:** package and targets, app entry point, `WindowGroup(for:
ProjectRef.self)`, open folder / recent projects, the `mrd` launcher,
`build-app.sh`, project `CLAUDE.md`, test targets, a
notification/menu-bar smoke test.

**Out:** any feature UI beyond a placeholder window.

## Tasks

- [x] `git init` is done; add `.gitignore` (`.build/`, `build/`, `*.app`,
      `.DS_Store`, `.swiftpm/`).
- [x] `Package.swift` (tools 6.2, `.macOS(.v26)`, Swift 6 language mode)
      with targets from ARCHITECTURE §2. Libraries can be empty stubs with
      one test each.
- [x] `Meridian` app target: `@main` App, `NSApplicationDelegateAdaptor`,
      `WindowGroup(for: ProjectRef.self)` with a placeholder view showing
      the project path.
- [x] Opening: File › Open Folder… (Cmd-O), File › Open Recent, a welcome
      window when no project is open, dropping a folder on the Dock icon.
      Opening an already-open project focuses its window.
- [x] `mrd` target: resolve path (default `.`), validate it's a directory,
      `open -b dev.meridian.app --args --project <abs>`; flags
      `--new-window` and `--version`; pass `PATH` through. The app handles
      launch arguments *and* re-open events.
- [x] `build-app.sh` adapted from vtx: release build of both products,
      `Info.plist` (bundle id `dev.meridian.app`, `LSMinimumSystemVersion
      26.0`, developer-tools category), `mrd` in `Contents/Resources/bin`,
      ad-hoc sign; `--install` copies to `/Applications` and symlinks
      `~/.local/bin/mrd`.
- [x] App icon placeholder (`Resources/AppIcon.svg` → `.icns` with a
      `make-icon.sh` like vtx).
- [ ] Smoke test: a debug-menu item that posts a `UNUserNotification` and a
      minimal `MenuBarExtra`, to confirm both work in an ad-hoc-signed
      bundle. Record the result in ADR 0001.
- [x] `CLAUDE.md` for Meridian: adapt vtx's style rules (final classes,
      caseless-enum namespaces, `///` docs explaining why, `// MARK:`,
      commit-message format, "commit only when asked"), commands, and the
      structure.
- [x] `README.md`: what Meridian is, build/install, `mrd` usage.

## Acceptance criteria

- [x] `swift build` has no warnings; `swift test` passes.
- [ ] `./build-app.sh --install` produces a working app and `mrd` on `PATH`.
- [ ] `mrd ~/some/dir` opens a window titled with the folder name; running
      it again focuses that window; `mrd --new-window` opens a second one.
- [ ] Cmd-O and Open Recent work; the last window closing shows the welcome
      window on reopen.
- [ ] The notification and menu-bar smoke test outcome is recorded.

## Kickoff prompt

```
We're starting Phase 00 of Meridian. Read docs/REQUIREMENTS.md,
docs/ARCHITECTURE.md, docs/decisions/, and docs/phases/00-scaffold.md.
Use ~/dev/vtx_terminal (build-app.sh, CLAUDE.md, Package.swift) as the
reference for build style and conventions. Propose a short plan, then
implement the phase. Tick tasks and acceptance criteria in the phase file
as you complete them, run swift build and swift test, and tell me what to
check by hand. Don't commit until I ask.
```
