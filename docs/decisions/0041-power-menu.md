# ADR 0041: The Power Menu

**Status:** Accepted (2026-12-18). Moves the command palette of
[ADR 0032](0032-command-palette.md) out of the title bar, replacing the
search field of [ADR 0015](0015-pane-switcher-search-and-tofu-item.md),
the replace row of [ADR 0027](0027-search-and-replace.md), the state
results in the Files pane of
[ADR 0028](0028-opentofu-workspaces-and-state.md) and the compact tabs of
[ADR 0019](0019-tofu-status-item-compact-tabs-and-root-row.md). The
prefixes of ADR 0032 and the file types of
[ADR 0023](0023-file-type-search.md) stay.

## Context

The palette was a ‹ button that grew into a field over the tabs, with its
rows in a list under it, its search results in the file tree's place and
replace in a row of its own: three places to look at. The user wanted no
icon or bar in the title bar, one popup in the middle of the window in the
app's plain, Vim-like look, the views reachable by typing, replace typed
on the same line, and commits and OpenTofu outputs searchable.

## Decision

- **One popup.** A `StatusMenuPopup` (ADR 0022) of a fixed 680 × 420
  points, centred in the window, so nothing moves as results change: a
  line to type on, rows of text with no icons, and a status line with the
  mode's name, the counts and what the keys do. Every result is a row in
  it; the Explorer's tree is never filtered or replaced.
- **Views.** `:tree`, `:term`, `:git` and `:tofu` (or the start of one)
  show a view and give it the keyboard, as do ⌘1, ⌘4, ⌘2 and ⌘3. `:42:7`
  still goes to a line. `:` and `/` open the menu from the tree, the Git
  page and the state tree, but not from the editor or the terminal, where
  they are text.
- **Replace on the line.** `/old => new` replaces text. The arrow counts
  only with a space on each side, and `\=>` searches for a literal one.
  Return replaces the chosen line and moves to the next, Shift-Return its
  file, Option-Return every match. Replacing all, or replacing with
  nothing, asks y or n on the status line. Open tabs change unsaved and
  undoably; other files are written at once, as before.
- **Commits.** In `#`, text that isn't plainly a git command also searches
  commit messages and hashes on every branch, tag and remote. The likelier
  reading comes first, so `#fetch` fetches and `#fix vpc` finds commits.
- **State.** In `%`, the search covers outputs as well as resources;
  `%output.` lists them all. A sensitive output shows as *sensitive*, can't
  be copied, and no output's value is ever matched (ADR 0004).
- **Early Return.** A Return pressed before the results for the text are
  in waits for them, so typing fast never opens the last search's result.

- **Find a file.** `@` lists the project's files, all of them until a name
  or path narrows them, and Return opens the chosen one in a tab. It lists
  files only, where `/` mixes names, folders and lines of text. (Added
  2026-12-19.)

## Consequences

- The title bar holds only tabs, + and the panel button.
- The menu remembers nothing. Shift-Command-P always opens it empty with
  the prefixes listed. Since 2026-12-19 a shortcut for one mode (Command-P
  for `@`) does too, with that prefix's row chosen so Return fills it in:
  the line holds only what was typed. `:` and `/` pressed in a pane count
  as typed.
- Return on one line has no question, since it changes one line on show;
  git, or Undo in an open tab, takes it back.
