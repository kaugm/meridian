# Phase 15: Command palette

**Goal:** turn the title bar's search field into a keyboard command
palette whose first character picks the mode: commands, git, files, a
line, the terminal, settings and OpenTofu
([ADR 0032](../decisions/0032-command-palette.md)).

**Depends on:** 06, 10, 11 (the Git and OpenTofu operations it runs)

## Scope

**In:** prefix parsing, word-wise fuzzy matching of actions, shell-word
splitting, `git` and `tofu` command lines read into the panes'
operations or a terminal tab, typing into a shell tab, the list under
the field, Shift-Command-P, path matching for `/`.

**Out:** a settings model the palette can search beyond the toggles that
are actions, palette history, running a `$` line in a chosen tab.

## Tasks

- [x] `MeridianCore`: `PaletteMode`, `PaletteInput`, `LinePosition`,
      `PaletteMatch`, `ShellWords`; `CommandGuard.refusal(shellLine:)`.
- [x] `MeridianGit.GitCommandLine` and `MeridianTofu.TofuCommandLine`.
- [x] Tests for each, and for refusing apply in `$` and `%`.
- [x] `FilesStore`: the mode comes from the query's prefix (no stored
      scope); `/` matches whole paths when the query has a `/`.
- [x] `CommandPalette` (rows and handlers), `PaletteList` under the field;
      Up, Down, Return, Tab; the prefix legend when empty; the mode's icon.
- [x] `TerminalStore.type(_:)`, `TofuStore.runInTerminal(_:)`.
- [x] View › Command Palette (Shift-Command-P); Command-P, Command-F,
      Shift-Command-F and Search OpenTofu State open their modes.
- [x] ADR 0032, REQUIREMENTS, ARCHITECTURE and README.

## Acceptance criteria

- [x] `swift build` has no warnings and `./test.sh` passes.
- [ ] Shift-Command-P opens the palette on `>`; `> new folder` and Return
      asks for a folder name in the selected folder.
- [ ] The empty palette lists the prefixes; clicking one fills it in.
- [ ] `# add .` stages everything; `# commit -m some message` commits it
      and the Source Control pane shows the commit; `# log --oneline -5`
      opens a terminal tab with the log.
- [ ] `/envs/prod/main` filters the tree by path; Return opens the first
      file.
- [ ] `:42:7` and Return moves the caret to line 42, column 7.
- [ ] `$ ls` runs in the terminal at its prompt, or a new tab, and shows
      the terminal; `$ cd x && tofu apply` is refused with the reason.
- [ ] `~ wrap` toggles Wrap Lines; `~` lists Open Settings….
- [ ] `% plan` opens the Plan sheet; `% state list` runs in a terminal
      tab in the root's folder; `% aws_vpc.main` lists state matches in
      the Explorer and Return inspects the first; `% apply` is refused.
- [ ] Command-F with `/vpc` typed switches to a text search for `vpc`.
