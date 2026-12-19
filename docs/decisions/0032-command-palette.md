# ADR 0032: The search field becomes a command palette

**Status:** Accepted (2026-12-15); the field and the list under it are
replaced by the popup of [ADR 0041](0041-power-menu.md), which keeps the
prefixes. Replaces the Files | Text | State
scope switch of [ADR 0015](0015-pane-switcher-search-and-tofu-item.md)
and [ADR 0028](0028-opentofu-workspaces-and-state.md) with prefixes, and
reverses REQUIREMENTS' "no command palette". The file-type words of
[ADR 0023](0023-file-type-search.md) and the replace row of
[ADR 0027](0027-search-and-replace.md) are unchanged.

## Context

The title bar's search field already searched three things, chosen with a
scope switch and Tab. Running anything else meant the menu bar, a pane's
context menu or a shortcut: fine for the mouse, slow from the keyboard,
and Git and OpenTofu have no menus at all (ADR 0017). Typing `git` or
`tofu` commands meant opening a terminal tab first. A keyboard-first
infrastructure workflow wants one place to type "new folder", "commit -m
…", "plan" or a line number.

## Decision

- **One field, a prefix per mode.** The field's first character picks
  what it does (`MeridianCore.PaletteInput`):

  | Prefix | Mode | Return |
  |---|---|---|
  | (none) | Search text, results in the Explorer | – |
  | `>` | Commands: the app's actions, fuzzy by words | runs the chosen action |
  | `#` | A git command line | the pane's operation, or git in a terminal |
  | `/` | Files by name; with a `/` in it, by path | opens the first match |
  | `:` | `line` or `line:column` in the selected tab | goes there |
  | `$` | A shell command | types it into a shell tab |
  | `~` | Settings | toggles the chosen setting |
  | `%` | A tofu command, or a resource to find in state | the pane's view, a terminal, or the first resource |

  No prefix stays text search, so Command-F and Shift-Command-F keep
  their meaning. A leading space escapes a prefix (` #include`).
- **Shortcuts pick the mode** and keep what was typed after the old
  prefix: Shift-Command-P (new, as in VS Code) opens on `>`, Command-P on
  `/`, Command-F and Shift-Command-F on text, View › Search OpenTofu
  State on `%`. The title bar's button, a plain left caret
  (SF Symbol `chevron.left`) in place of the magnifying glass, opens the
  field as it was left.
- **A list under the field** for the command-like modes, drawn like the
  replace row (floating over the editor). Up and Down choose, Return
  runs, Tab fills in an example; running a row closes the palette. The
  empty field lists the prefixes. Searches (text, `/`, `%` with a
  resource) keep their results in the Explorer, as before. The field's
  leading icon shows the mode; the scope switch is gone.
- **`>`** lists `MeridianCommands.paletteActions` that are enabled now,
  matched word by word in any order (`PaletteMatch`): `new folder`
  finds New Folder…. Edit's selector-based commands are left out: they
  act on the first responder, which is the palette's field.
- **`#`** (`MeridianGit.GitCommandLine`): `add .` / `-A` / `--all`
  stage all, `commit -m message` (quoted or not) commits what is staged
  through the Source Control pane, bare `fetch`, `pull` and `push` run
  as the pane's buttons do. Anything else (`push origin main`, `log`,
  `stash`), or a commit with nothing staged, runs as typed in a terminal
  tab, where git can print and ask for credentials; the pane refreshes
  when it ends. Words are split as a shell would (`ShellWords`) but run
  without one.
- **`$`** types the line and Return into the selected shell tab when it
  is at its prompt, else another idle shell tab, else a new one (waiting
  for its first prompt), and shows the terminal. It runs in the user's
  shell, with their aliases and history.
- **`%`** (`MeridianTofu.TofuCommandLine`): a tofu subcommand (or a
  global option) is a command; anything else searches the state, as the
  State scope did. Bare `plan`, `validate`, `fmt` and `init` open the
  pane's own views for the shown root; everything else runs in a
  terminal tab in that root's folder with its context (ADR 0004).
- **Never apply** (ADR 0029). `% apply` and `% destroy` are refused by
  `CommandGuard` as before. `$` lines are checked too
  (`CommandGuard.refusal(shellLine:)`): every command of a list or
  pipeline, after variable assignments and wrappers like `env`, so
  `$ cd prod && tofu apply` is refused and the row says why. Meridian
  never types an apply for the user, even one they wrote.
- **`~`** lists the settings that have actions (Wrap Lines, Show Line
  Numbers, Show Ignored Files) and Open Settings…. Settings has no
  searchable model yet; more can be added as actions.

## Consequences

- REQUIREMENTS' "no command palette and no Quick Open" no longer holds:
  menus stay the primary, discoverable surface, and the palette is the
  keyboard's way to the same `MeridianAction` definitions.
- Text that starts with a prefix character needs a leading space to be
  searched as text.
- `# add .` stages everything in the repository (`git add -A`), not only
  the project folder, when the project is a subfolder of a repository.
- A `$` line is checked for apply by its words, not by a shell: an apply
  hidden in a script or alias isn't caught, as it isn't when the user
  types in the terminal themselves.
- `# commit -m` replaces the Source Control pane's commit message draft.
