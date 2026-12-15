# Meridian Phases

Each phase is a self-contained slice you can run in one Claude Code session
(sometimes two). It ends in a working, buildable app with something new to
try. Phases are ordered by dependency. Run them in order unless a phase's
**Depends on** line says otherwise.

| # | Phase | Depends on | Result you can try |
|---|---|---|---|
| 00 | [Scaffold and launcher](00-scaffold.md) | none | `mrd .` opens an empty Meridian window for the folder |
| 01 | [Window shell and Exec](01-window-shell.md) | 00 | Sidebar modes, toolbar, menus, Settings, `.meridian.toml`, subprocess layer |
| 02 | [Files sidebar and preview](02-files.md) | 01 | Browse, filter, favorites, plain preview |
| 03 | [Editor core](03-editor-core.md) | 02 | Open, edit, save files in tabs |
| 04 | [Syntax, folding, Markdown](04-syntax.md) | 03 | Highlighted YAML/JSON/HCL, folding, breadcrumbs, rendered Markdown |
| 05 | [Embedded terminal](05-terminal.md) | 01 | Bottom terminal panel with tabs |
| 06 | [Git: changes, staging, commit, diff](06-git-changes.md) | 04 | File-level staging, commit, inline diff, badges |
| 07 | [Git: history, branches, remotes](07-git-history.md) | 06 | Log, branches, fetch/pull/push |
| 08 | [YAML and JSON tools](08-yaml-json.md) | 04 | Validate, format, minify, re-indent, go to key, JSON inspector |
| 09 | [AWS profiles](09-aws.md) | 05 | Scoped profile, STS identity, SSO login, menu bar extra, expiry notifications |
| 10 | [OpenTofu: workspaces and state](10-tofu-state.md) | 08, 09 | Workspace view/switch, state tree and inspector |
| 11 | [OpenTofu: validate, fmt, plan](11-tofu-plan.md) | 10 | Diagnostics, fmt preview, structured plan view |
| 12 | [Git: hunk staging, side-by-side](12-git-advanced.md) | 07 | Stage/unstage/discard hunks, side-by-side diff |
| 13 | [Hardening and performance](13-hardening.md) | all | Budgets met, edge cases handled, polish |
| 14 | [More languages and linters](14-languages-and-linters.md) | 04, 08 | Python/JavaScript/Swift highlighting, ruff/ESLint/yamllint/SwiftLint/TFLint problems in open files |
| 15 | [Command palette](15-command-palette.md) | 06, 10, 11 | Prefixes in the search field: `>` commands, `#` git, `/` files, `:` line, `$` terminal, `~` settings, `%` OpenTofu |

05 only needs 01, so it can run any time after it. 08 can run before 06–07.

## How to run a phase

1. Open Claude Code in this repo (`~/dev/meridian`).
2. Paste the phase file's **Kickoff prompt**.
3. Claude reads `CLAUDE.md`, `docs/REQUIREMENTS.md`,
   `docs/ARCHITECTURE.md` and the phase file, proposes a short plan for the
   phase, then implements it.
4. The phase is done when every **Acceptance criteria** box is checked,
   `swift build` has no warnings, and `./test.sh` passes. Tick the boxes in
   the phase file as part of the work.
5. Ask Claude to commit. Phases 00–05 (the base app) are committed
   straight to `main`. From Phase 06 on, each phase gets its own branch
   (`phase/NN-name`), merged to `main` when accepted.

If a phase changes a decision, Claude updates `REQUIREMENTS.md`,
`ARCHITECTURE.md` or adds an ADR in `docs/decisions/` in the same phase, so
the docs stay the source of truth.
