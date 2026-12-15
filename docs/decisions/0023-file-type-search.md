# ADR 0023: File types in the search field

**Status:** Accepted (2026-12-13). Adds to the search field of
[ADR 0015](0015-pane-switcher-search-and-tofu-item.md).

## Context

Infrastructure repos mix OpenTofu (`.tf`, `.tfvars`), YAML, JSON and
scripts, and a common question is "show me just the Tofu files" or "find
`aws_vpc` in the `.tf` files". The fuzzy name filter can't say that:
`tf` also matches `terraform.tfvars`, `Taskfile` and `outputs.tf`'s
siblings by letter. A separate "files to include" field, as VS Code has,
would be a second field in a title bar that holds one.

## Decision

- **Type words.** In either scope, a word that starts with `.` or `*.`
  followed by letters, digits, `_`, `-` and inner dots (`.tf`, `*.tfvars`,
  `.tf.json`) is a file type, not text (`MeridianCore.FileTypeQuery`).
  A file matches when its name ends with one of the types, ignoring
  case; several types mean any of them. The rest of the words, joined by
  single spaces, are the query.
- **Files.** Only files of those types match, and folders don't match by
  name. With nothing else typed, every file of those types shows, with
  its type highlighted, up to 10,000 (the name filter keeps its 500: past
  that a fuzzy ranking is noise, but every `.tf` file is as relevant as
  the next). With text too, it is the usual fuzzy match among them.
- **Ignored files count.** The search's index is git's list of files it
  does not ignore, so `terraform.tfvars`, `.terraform.lock.hcl`, state
  files and `.env` were never found by type. A type search adds the
  git-ignored files that sit outside ignored folders
  (`IgnoredPaths.looseFiles`, from the ignore query the tree already
  runs), drawn dimmed like ignored rows, whether or not Show Ignored
  Files is on. Files inside ignored folders (`.venv/`, `build/`,
  `.terraform/`) and anything the excludes hide stay out, so `.py` or
  `.tf` isn't flooded by vendored copies.
- **Text.** The types narrow which files are read. A query of types alone
  (`.tf`) is searched as text instead, since there is nothing to find in
  the filtered files otherwise.
- **Discoverable in place.** The Files placeholder reads "Search files or
  types". No chips or extra controls (the UI stays flat).

## Consequences

- Searching text for a literal word like `.tf` alongside other words needs
  the regular-expression toggle (`\.tf`). Words containing `/`, `*` other
  than a leading `*.`, or a trailing dot stay text.
- Text queries with types lose runs of spaces between words.
- Name searches without a type still leave ignored files out, as the tree
  does. *Amended 2026-12-14:* the tree now shows loose ignored files
  (dimmed) with Show Ignored Files off, so name searches include them too
  (`FileVisibility.isLooseIgnoredFile`).
- Phase 10 adds a state-resource search to the same field (a resource type
  such as `aws_vpc`); see `docs/phases/10-tofu-state.md`.
