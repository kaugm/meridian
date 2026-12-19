# ADR 0038: Problem counts for the focused file, and syntax checks

**Status:** Accepted (2026-12-18). Changes what the status bar counts in
[ADR 0026](0026-yaml-json-tools.md), adds checkers to
[ADR 0031](0031-more-languages-and-external-linters.md) and removes the
problem scan of [ADR 0033](0033-event-driven-refresh.md).

## Context

The status bar added up every problem Meridian knew of: the background
YAML and JSON scan of the project, open files' checks and linters, and the
last `tofu validate`. The numbers rarely described the file on screen.

A zero could also mean that nothing had looked. SwiftLint reports style
but not syntax errors, JavaScript without ESLint wasn't checked, and
shell scripts never were.

## Decision

- **Focused file only.** The counts and the Problems popup cover the
  selected tab's file, from every source. The exception is the popup
  opened by a `tofu validate`, which also lists the root's other files.
- **No background scan.** With the counts gone from it, the scan of every
  YAML and JSON file served only Go › Next Problem, so it is removed. That
  command now steps through everything found in the focused file, linters
  included, then other open files and the last `tofu validate`'s.
- **Syntax checks** by the languages' own parsers, as more `Linter`s on
  the live text: `swiftc -parse` (Swift) and `bash -n` (shell) always,
  `node --check` (JavaScript) only when ESLint is missing, off or gives
  no report. None runs the file. Each has its switch in Settings › Tools.
- **No false alarms.** Node isn't given JSX, TypeScript, Deno or Bun
  files; bash isn't given zsh or `.env` files. Errors on bash 4 operators
  are dropped, since macOS ships bash 3.2.
- **TypeScript** files go to ESLint, if the project has it.
- **An empty popup says what checked the file**, or why nothing did.
- **Caret** reads "24:12".

## Consequences

- One more short process per pause in typing for Swift (about 80 ms and
  37 MB) and shell (a few ms); for JavaScript, Node (about 140 ms, 38 MB)
  in ESLint's place. They exit when done, so idle cost stays zero.
- A YAML or JSON mistake in a file that isn't open goes unnoticed until
  it is opened.
- The search index is no longer built when a project opens, as the scan
  did; the first search builds it.
- Markdown, TOML and Dockerfiles have no checker.
- `bash -n` stops reading at the first error, so `RunningProcess` turns
  SIGPIPE off for the pipe it writes standard input to.
