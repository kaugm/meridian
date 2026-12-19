# ADR 0027: Replace in the search field, and Command-F

**Status:** Accepted (2026-12-14); the replace row is replaced by
`/old => new` in [ADR 0041](0041-power-menu.md). Adds to the search field of
[ADR 0015](0015-pane-switcher-search-and-tofu-item.md) and
[ADR 0023](0023-file-type-search.md); replaces the native find bar as
the editor's Find.

## Context

The title bar's search field finds text across the project, but changing
what it finds meant opening each file. The editor's native find bar
(`NSTextFinder`) could replace, but only in one file, and it was a second
search UI with its own field, options and shortcut (Command-F), beside
the one in the title bar. Infrastructure edits are often project-wide: a
renamed variable, a module source, a region.

## Decision

- **A replace row under the field.** In the Text scope a chevron at the
  field's left shows a second row: the field grows down into a two-row
  panel that floats over the top of the editor (the title bar sits above
  the editor in z-order), the query above and the replacement below,
  their text lined up. Return in the row, or its Replace All button,
  replaces every match; Escape hides the row. The row hides in the Files
  scope and closes with the field.
- **What it replaces is what the search found.** Matching stays line by
  line with empty matches skipped (`TextSearch.replace`), so a replace
  changes exactly the matches listed. Replace All covers every file the
  search read, not only the first 1,000 matches the list shows. Plain
  text replaces literally; with the regular-expression toggle, `$1`
  inserts a capture group (`Query.template(for:)`).
- **Previewed and local in the list.** While the row is open each result
  shows its match struck through on the removed colour and the
  replacement after it on the added colour. Hovering a line offers to
  replace that line's matches; hovering a file's header, that file's.
- **Open tabs change in the editor.** A file open in a tab is changed as
  one undoable edit ("Undo Replace") and left unsaved. Other files are
  read and written by `TextFile`, keeping encoding, BOM and line
  endings, off the main actor; files the search skips (over 2 MB or
  binary) are skipped. Replace All asks first, with the counts, since
  files on disk can't be undone from the app (git can).
- **The search reads unsaved tabs.** The text search reads a tab's
  unsaved text in place of its file, so the list (and a replace) agrees
  with what the editor shows.
- **Command-F opens the search field on Text**, whatever scope it last
  used (Edit › Find › Find; Shift-Command-F stays as its VS Code
  alias); Option-Command-F opens it on Text with the replace row. They take over Edit › Find from the native find bar. Find Next and
  Previous (Command-G, Shift-Command-G) and Use Selection for Find
  (Command-E) stay on `NSTextFinder` in the selected editor: a plain-text
  search puts its query on the system find pasteboard, as Mac find
  fields do, so Command-G steps through it in the open file.

## Consequences

- There is no in-file-only find bar any more; finding in the current file
  is the project search plus Command-G. A file-scoped search (a type word
  narrows it, `.tf`) covers most of the rest.
- A replace on disk normalizes a file's mixed line endings to its most
  common one, as saving it from the editor would.
- The list doesn't refresh as a tab is typed in, only when the search
  runs again (a query change, a save, or a replace).
- Regular-expression queries don't reach the find pasteboard, so
  Command-G keeps the last plain query.
