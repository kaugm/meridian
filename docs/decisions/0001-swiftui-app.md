# ADR 0001: Native SwiftUI app, with AppKit where it matters

**Status:** Accepted (2026-12-12). This supersedes the TUI plan.

## Context

The project started as a terminal app (Ops) and became a native macOS app
(Meridian). The kickoff answers set macOS 26+, one window per project, an
embedded terminal, and SwiftPM with no Xcode project.

## Decision

- **SwiftUI** owns windows, the sidebar (`NavigationSplitView`), toolbars,
  menus (`CommandMenu`/`CommandGroup`), Settings, sheets and
  alerts. State uses **Observation** (`@Observable`), with no third-party
  architecture framework (no TCA).
- **AppKit through `NSViewRepresentable`** where SwiftUI is not enough:
  - the editor (NSTextView on TextKit 2; ADR 0002),
  - the terminal (SwiftTerm's `LocalProcessTerminalView`, as in vtx),
  - the diff view (a TextKit 2 view sharing the editor's highlighting),
  - any tree or list that measures too slow in SwiftUI at monorepo scale
    (fall back to `NSOutlineView`; decided by measurement in Phase 02:
    the file tree is an `NSTableView` of flat rows, ADR 0005).
- **Services are actors** (`Exec`, `GitService`, `TofuService`,
  `AWSService`). Views talk to `@MainActor` stores, which call the
  services.
- **SwiftPM only.** `build-app.sh` builds release binaries, writes
  `Info.plist`, assembles `Meridian.app` with `mrd` in
  `Contents/Resources/bin`, and ad-hoc signs it, as vtx does.
  `--install` copies the app to `/Applications` and symlinks
  `~/.local/bin/mrd`.

## Consequences

- vtx becomes **much more reusable** than it was for the TUI plan: SwiftTerm
  integration, shell integration, the cmark-gfm/WebKit Markdown preview and
  `FileWatcher` carry over almost directly (ARCHITECTURE §8).
- An ad-hoc-signed bundle can still post `UserNotifications`. Phase 00
  includes a smoke test so we find out early if permissions misbehave.
  (A `MenuBarExtra` was planned too and later dropped: Meridian shows no
  menu bar icon; see REQUIREMENTS.)
- Not sandboxed, so not eligible for the App Store, which is acceptable.

## Smoke test (Phase 00)

Debug › Post Test Notification exercised notifications in the
ad-hoc-signed bundle. The Debug menu has since been removed; a background
push or plan finishing exercises them now.

- Notifications: _pending: run from `/Applications/Meridian.app` and record
  the alert's outcome here._
