# Phase 14: More languages and linters

**Goal:** highlight the code that lives beside the configuration (Python,
JavaScript, Swift), and underline what the user's own linters find in
open files ([ADR 0031](../decisions/0031-more-languages-and-external-linters.md)).

**Depends on:** 04, 08 (the diagnostics pipeline)

## Scope

**In:** tree-sitter grammars and highlight queries for Python, JavaScript
and Swift; a `MeridianLint` library that runs ruff, ESLint, yamllint,
SwiftLint and TFLint through `Exec` and parses their reports into
`Diagnostic`s; a per-window `LintStore` that lints open files on open,
after typing and on save; linter switches in Settings › Tools.

**Out:** language servers (type errors, completion, hover), TypeScript,
tree-sitter `ERROR` nodes as generic syntax errors, linting files that
aren't open, quick fixes.

## Tasks

- [x] Grammars for Python, JavaScript and Swift in `Package.swift`, pinned
      to versions whose manifests build as dependencies.
- [x] `SyntaxLanguage` cases, detection by extension and `#!` line, and
      our own highlight queries mapped to the existing roles; tests for
      each.
- [x] Status bar names and comment tokens for Swift and JavaScript.
- [x] `MeridianLint`: `Linter` definitions (arguments, working directory,
      stdin or saved file, project-local installs), report parsers for
      each tool, column conversion to UTF-16, `LintService` actor over
      `Exec`; tests with report fixtures and a stand-in executable.
- [x] Linters as `Tool`s; `AppSettings` switch per linter, on by default.
- [x] `LintStore`: runs on open, 600 ms after typing (stdin linters) and
      on save (TFLint), cancels stale runs, drops stale results, clears a
      closed tab's problems, logs a failing linter once.
- [x] `.lint` origin in `ProblemsStore`; buffers show linter and `tofu
      validate` problems together.
- [x] Settings › Tools: **Lint open files** switch for each linter.
- [x] ADR 0031, ARCHITECTURE, REQUIREMENTS, CLAUDE.md and README.

## Acceptance criteria

- [x] `swift build` has no warnings and `./test.sh` passes.
- [x] A Python, JavaScript and Swift file are highlighted in the bundled
      app, and the status bar names their language.
- [x] With ruff installed, an unused import in an open `.py` file is
      underlined, and commenting it out (unsaved) clears the squiggle a
      moment after typing stops. (The Problems popup itself wasn't seen:
      it is a panel the background screenshot doesn't capture.)
- [x] With ESLint and a project config, problems in an open `.js` file
      are underlined (ESLint 10.17 from `node_modules/.bin`); without a
      config, ESLint prints no report, which is a logged failure, not a
      problem.
- [x] With yamllint installed, a trailing space in a YAML file shows a
      yamllint problem (yamllint 1.38).
- [x] A YAML syntax error shows once (from the built-in check), not
      twice: the status bar's error count adds up without a second one.
- [x] With TFLint installed (0.66), an unused variable in a `.tf` file is
      flagged when it opens; using it and saving clears the warning, and
      it stays while the change is unsaved.
- [x] SwiftLint (0.65) works with only the Command Line Tools installed:
      Meridian sets `TOOLCHAIN_DIR` for it when `xcode-select -p` is the
      CLT, or it would crash loading SourceKit.
- [x] Each parser is tested against output captured from the real tool.
- [x] Turning a linter off in Settings › Tools clears its problems in
      open files, and turning it back on brings them back.
- [x] With a linter not installed (ESLint, SwiftLint), its files show no
      problems and no errors.

Also changed while checking: TFLint errors show their short `summary`
instead of the paragraph-long `message`, and `ExecOptions` gained
`environment` for variables one tool needs. A line's number in the gutter now takes the
colour of its worst problem, not its first (a yamllint warning at column 1
hid an error later on the same line).

## Kickoff prompt

> Read `CLAUDE.md`, `docs/REQUIREMENTS.md`, `docs/ARCHITECTURE.md`,
> ADR 0031 and `docs/phases/14-languages-and-linters.md`. Check the
> remaining acceptance boxes in the bundled app with each linter
> installed, fix what doesn't hold, and tick them.
