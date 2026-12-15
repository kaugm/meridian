# ADR 0031: Python, JavaScript and Swift highlighting, and external linters

**Status:** Accepted (2026-12-14). Extends
[ADR 0003](0003-syntax-and-formats.md)'s language set beyond the formats
of an infrastructure repository, and adds a third source of
`Diagnostic`s beside the YAML/JSON check
([ADR 0026](0026-yaml-json-tools.md)) and `tofu validate`
([ADR 0029](0029-opentofu-validate-fmt-plan.md)).

## Context

Infrastructure repositories hold more than configuration: Lambda handlers
in Python and JavaScript, helper scripts, and sometimes Swift tools. They
showed as plain text, and the only problems Meridian found were YAML and
JSON syntax errors and the last `tofu validate`. The user asked for
highlighting and linting in Python, JavaScript, YAML, JSON, Swift and
HCL, with problems underlined in the editor.

The editor already had everything to show problems: `Diagnostic` in Core,
squiggles and gutter colours in `CodeEditorView`, and `ProblemsStore` with
its status bar counts and popup. What was missing were grammars and
something to find problems beyond syntax.

## Decision

### Highlighting

- **Three more tree-sitter grammars:** `tree-sitter-python`,
  `tree-sitter-javascript` and `alex-pinkus/tree-sitter-swift`, with our
  own highlight queries in `HighlightQueries`, mapped to the existing
  `SyntaxRole`s (no new roles or colours). Plain identifiers stay in the
  text colour; names are coloured where they are declared or called.
- **Detection:** `.py/.pyi/.pyw`, `.js/.mjs/.cjs/.jsx`, `.swift`, and
  `#!` lines naming `python`, `node`/`deno`/`bun` or `swift`. TypeScript
  is not included.
- **Pins.** Python is pinned to exactly 0.23.6 and JavaScript to 0.23.1:
  from 0.25.0 their manifests add `src/scanner.c` only if `FileManager`
  finds it, which it doesn't when SwiftPM reads a dependency (the same
  problem that pins YAML to 0.7.0). Swift's main branch doesn't commit
  the generated parser, so it is pinned to the `0.7.4-with-generated-files`
  tag. Its `parser.c` is 22 MB, which lengthens a clean build.

### Linters

- **Run the user's own linters through `Exec`** (ADR 0004), not a
  language server: ruff (Python), ESLint (JavaScript), yamllint (YAML),
  SwiftLint (Swift) and TFLint (`.tf`/`.tofu`). JSON needs none: the
  built-in check is complete. Each linter's machine-readable report is
  parsed into `Diagnostic`s by the new `MeridianLint` library (Core
  only), so the editor underlines them like any other problem.
- **Optional, and quiet when absent.** A linter that isn't installed is
  skipped without a word. A project-local install (`node_modules/.bin`,
  `.venv/bin`, `venv/bin`) wins over the search path, as in other
  editors: it is the version the project pins, with its plugins. A
  linter that runs but gives no report (no ESLint config, a missing
  TFLint plugin) shows nothing; the failure is logged once.
- **When.** Linters that read standard input (all but TFLint) check the
  live text when a file opens and 600 ms after typing stops, so unsaved
  text is linted. TFLint reads its module from disk, so it runs when a
  file opens or is saved, and only when the buffer is clean. A newer
  edit cancels a run still going; a result for text that has changed
  since is dropped.
- **Size limits** (Phase 13). Files over 1 MB aren't linted: yamllint
  took 31 s and 280 MB on a 5 MB file, past the 30 s timeout, so the run
  cost everything and returned nothing. From 256 KB, stdin linters run
  when the file opens and is saved, not after every pause in typing.
- **Only open files.** Linting the whole project would start a process
  per file; the background YAML/JSON scan stays the project-wide check.
  A closed tab's linter problems go with it.
- **Configuration is the linter's own.** Each runs in the project root
  (TFLint in the file's folder) and finds `pyproject.toml`/`ruff.toml`,
  `eslint.config.js`, `.yamllint`, `.swiftlint.yml` or `.tflint.hcl`
  itself. Meridian adds no rules.
- **Severity.** ESLint, yamllint, SwiftLint and TFLint severities map
  onto error and warning (TFLint's notice is a warning). Ruff has none:
  syntax errors are errors, rules are warnings. yamllint's syntax errors
  are dropped, since the built-in YAML check reports them already.
- **Columns** are converted to the UTF-16 units `Diagnostic` uses: ESLint
  and SwiftLint already count those; ruff, yamllint and TFLint count
  Unicode characters.
- **SwiftLint without Xcode.** SwiftLint loads SourceKit from Xcode's
  toolchain and crashes when only the Command Line Tools are installed.
  When `xcode-select -p` names the CLT and the user hasn't set
  `TOOLCHAIN_DIR`, Meridian sets it to the CLT for SwiftLint, through a
  new `ExecOptions.environment` (extra variables, never credentials).
- **Settings.** Each linter is a `Tool` in Settings › Tools, with a path
  override, a version check and a **Lint open files** switch (on by
  default). Turning one off clears its problems.

## Consequences

- Python, JavaScript and Swift files are highlighted, and Toggle Comment
  and the status bar name them properly.
- Problems in a file now come from up to three sources: its own check,
  the last `tofu validate`, and its linters. The editor shows them
  together; the Problems store keeps them apart (`.editor`, `.scan`,
  `.tofu`, `.lint`).
- Type errors (pyright, tsc, the Swift compiler) are out of reach: that
  would need language servers, which are left for later.
- Tier A from the discussion (tree-sitter `ERROR` nodes as syntax errors
  in any language) is not part of this; ruff and ESLint report syntax
  errors themselves.
