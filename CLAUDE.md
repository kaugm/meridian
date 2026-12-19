# Meridian

A native macOS workspace for infrastructure repos: files, editor, terminal,
Git, OpenTofu and AWS profiles in one window per project. Opened from a
terminal with `mrd .`.

Read `docs/REQUIREMENTS.md` (settled decisions; it wins over
`ops-devops-workspace-prompt.md`), `docs/ARCHITECTURE.md`, `docs/decisions/`
and the current phase file in `docs/phases/` before starting work.

## Tech Stack

- **Swift 6.2** tools, **Swift 6 language mode**, SwiftPM only: no
  `.xcodeproj`. Builds with the Command Line Tools; Xcode is not required.
- **Target: macOS 26+.**
- **SwiftUI** for windows, sidebar, toolbar, menus and Settings (no
  `MenuBarExtra`: the app shows no menu bar icon); **AppKit** through
  `NSViewRepresentable` where SwiftUI falls short (editor, terminal, diff
  view, very large lists). State uses
  **Observation** (`@Observable`); no TCA or other architecture framework.
- Services are **actors**; views talk to `@MainActor` stores that call them.
- Dependencies are listed and justified in ARCHITECTURE §6. Don't add one
  without asking.

## Commands

```sh
swift build                  # debug build
./test.sh                    # run the tests (use this, not bare `swift test`)
./build-app.sh               # release build, bundle, ad-hoc sign -> build/Meridian.app
./build-app.sh --install     # also copy to /Applications and link ~/.local/bin/mrd
open build/Meridian.app      # run the bundled app
build/Meridian.app/Contents/MacOS/Meridian --benchmark-file-tree out.json   # ADR 0005 numbers
build/Meridian.app/Contents/MacOS/Meridian --benchmark-editor out.json      # ADR 0002 numbers
build/Meridian.app/Contents/MacOS/Meridian --benchmark-terminal out.json    # Phase 05 checks
build/Meridian.app/Contents/MacOS/Meridian --benchmark-budgets out.json     # Phase 13: 5k state, 10k git status
./make-icon.sh               # regenerate Resources/AppIcon.icns (needs: brew install librsvg)
```

- With only the Command Line Tools, bare `swift test` compiles without Swift
  Testing and "passes" having run nothing. `test.sh` adds the framework
  path and fails if no test ran.
- The Command Line Tools don't ship SwiftUI's macro plugins: `@Entry` and
  `#Preview` don't compile. Write `FocusedValueKey`/`EnvironmentKey`
  conformances by hand. The 6.2 compiler also crashes on
  `Observations { @MainActor in … }` in the app target; use
  `withObservationTracking` instead. `test.sh` builds with cross-import
  overlays off, so overlay APIs (SwiftUI's `quickLookPreview`, for one)
  break the test build even though `swift build` accepts them: run
  `./test.sh` before calling a change done.
- Never ask an `NSTextView` for `layoutManager`: it silently rebuilds the
  view on TextKit 1. `CodeTextView` asserts on that switch in debug builds.
- `build-app.sh` writes `Info.plist` inline and reads the version from
  `Sources/MeridianCore/Version.swift`; bump it there.

## Code Style

- Follow the existing code; there is no SwiftLint or swift-format config.
  4-space indentation.
- Classes are `final` unless they must be subclassed. Use caseless `enum`s as
  namespaces for stateless helpers (`AppPaths`, `SmokeTest`, `WindowID`).
- Group members with `// MARK: Section` comments (no dash, except
  `// MARK: - ` before an extension).
- Every type and non-trivial function gets a `///` doc comment that explains
  *why* and how it fits the app, not just what it does. Plain, concise prose.
- Library targets have **no SwiftUI dependency** (`MeridianEditor` is AppKit
  only), and feature libraries never import each other; the `Meridian` app
  target composes them (ARCHITECTURE §2). Put testable logic in a library,
  not the app target (e.g. `MrdArguments` lives in MeridianCore, not `mrd`).
- Keep `mrd` tiny and Foundation-only.
- No `print` debugging left in committed code; use `os.Logger` with
  subsystem `dev.meridian.app`.
- Never log or pass the *values* of credential environment variables; only
  their names (ADR 0004).

## Project Structure

```
Package.swift            targets: Meridian (app), mrd (CLI), 8 libraries + a test target each
Sources/
  Meridian/              @main App, scenes, AppDelegate, AppModel
    Commands/            MeridianAction, MeridianCommands (every action + the menu bar)
    Settings/            Settings window (General, Editor, Terminal, Tools)
    Shell/               ProjectModel, project window, feature stores, PowerMenu (popup, keys) and CommandPalette (its rows), CommandFailure, welcome
    Files/               FilesStore, Files sidebar, FileTreeTable (NSTableView), search and replace
    Editor/              EditorStore (tabs, saving, recovery), Buffer, editor area, format commands,
                         Go to Key (KeyFinder), JSON inspector
    Terminal/            TerminalStore, TerminalSession (SwiftTerm view), panel, TerminalProfile
    Git/                 GitStore, Source Control pane (page, commit popup), history, branches, diff view, status bar Git popups
    AWS/                 AWSStore (profiles for the OpenTofu pane's profile switcher)
    Lint/                LintStore (runs the installed linters on open files, ADR 0031)
    Tofu/                TofuStore, OpenTofu pane, state tree (resources and outputs), resource inspector,
                         validate/fmt (TofuStore+Checks), plan popup (options), session, output and plan view
    Debug/               file tree, editor, terminal and budget benchmarks
  mrd/                   CLI launcher
  MeridianCore/          Exec, CommandGuard (no tofu apply), CommandPalette (prefixes, ShellWords), ANSIText, ExecutionContext, SearchPath, AppSettings, ProjectConfig,
                         ProjectState, ProjectRef, LaunchRequest, MrdArguments, RecentProjects, Diagnostic,
                         FileTree, DirectoryReader, DirectoryWatcher, FileWatcher, FileVisibility,
                         FuzzyMatch, FileTypeQuery, FileOperations, FileIndex, TextFile, RecoveryStore, ShellLaunch,
                         Notifier
  MeridianEditor/        CodeEditorView (TextKit 2 NSTextView + gutter), LineIndex, TextEditing
  MeridianSyntax/
  MeridianFormats/       JSONParser, JSONDocument (lazy DOM), JSONFormatter, YAMLValidator (Yams),
                         YAMLReindent, outlines and Go to Key search
  MeridianGit/           GitService (via Exec), GitCommandLine, status/diff/branch/log parsers, remote commands, word diff, badges
  MeridianTofu/          TofuCommandLine, root detection, init check, workspaces, TofuState index + search, tree rows, SensitiveMask,
                         source locator, validate/fmt parsers, plan model + attribute diff, plan request,
                         TofuService (via Exec)
  MeridianAWS/           AWSProfiles (profile names from ~/.aws; the rest of Phase 09 was skipped)
  MeridianLint/          Linter (ruff, ESLint, yamllint, SwiftLint, TFLint; syntax: swiftc, node, bash), report parsers, LintService (via Exec)
Tests/                   one target per library (Swift Testing)
Resources/               AppIcon.svg (source) and AppIcon.icns (generated)
docs/                    REQUIREMENTS, ARCHITECTURE, decisions/ (ADRs), phases/
```

Runtime files: `~/Library/Application Support/Meridian/` (e.g.
`recents.json`); settings in `UserDefaults` (`dev.meridian.app`).

## Important Rules

- **Phases.** Work follows `docs/phases/`. Tick task and acceptance boxes in
  the phase file as they are done. If a phase changes a decision, update
  `REQUIREMENTS.md`, `ARCHITECTURE.md` or add an ADR in the same change.
- **Never apply.** `CommandGuard` makes `Exec` and `runInteractive` refuse
  `tofu`/`terraform` `apply` and `destroy`; a test scans the sources for
  such arguments (ADR 0029). Don't work around it.
- **Running tools** always goes through `Exec` with the window's
  `ExecutionContext` (ADR 0004), never `Process` directly (only `Exec`, the
  login-shell PATH probe and `mrd` use it). Interactive commands (prompts,
  SSO login) go through `TerminalStore.runInteractive`, which builds its
  environment with `ShellLaunch` from the same context. Failures show
  `CommandFailureView`; a missing tool shows `ToolMissingView`.
- **Actions** are defined once in `MeridianCommands` and rendered with
  `ActionMenuItem` / `ActionButton`; don't hand-write a menu item or button
  for an action that has a definition.
- **Opening projects** always goes through `LaunchRequest` →
  `AppModel.open(_:)`, whether it came from `mrd`, a Dock drop, Open Recent
  or launch arguments. Every scene declares `handlesExternalEvents(matching:
  [])` so SwiftUI doesn't open stray windows for incoming URLs.
- **Long lists** (10k rows) use flat rows in an AppKit table updated by
  changed span, not a SwiftUI `List` (ADR 0005).
- **Keyboard shortcuts:** show them in menus, and check for collisions with
  system-wide macOS shortcuts and the embedded terminal's needs.
- **Keep `README.md` in sync** with user-visible changes: features,
  shortcuts, `mrd` usage.

## Testing

- `swift build` must have no warnings, and `./test.sh` must pass.
- Unit tests use **Swift Testing** (`import Testing`, `@Test`, `#expect`).
- Verify UI changes by running the bundled app (`./build-app.sh && open
  build/Meridian.app`, or `--install` to test `mrd`) and give the user a
  manual checklist for what can't be automated.

## Git Workflow

- `main` is the primary branch. Phases 00–05 build the base app and are
  committed straight to `main`. From Phase 06 on, each phase gets its own
  branch (`phase/NN-name`), merged to `main` when accepted.
- **Commit only when asked.** One logical change per commit.
- Commit messages: a short imperative subject with no trailing period, a
  blank line, then a plain-prose body explaining what changed and why,
  wrapped at ~72 columns. Spell out key names (Command-O, Control-Option).
- Don't commit build output (`.build/`, `build/`, `*.app`), `.swiftpm/` or
  `.DS_Store`; they are in `.gitignore`.
