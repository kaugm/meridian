# ADR 0029: OpenTofu validate, fmt and plan

**Status:** Accepted (2026-12-14). Phase 11. Builds on
[ADR 0026](0026-yaml-json-tools.md) (the diagnostics pipeline) and
[ADR 0028](0028-opentofu-workspaces-and-state.md) (roots and viewed
workspaces). Keeps ADR 0017: there is no Tofu menu.
[ADR 0046](0046-direct-fmt-and-plan-output-in-the-editor-area.md) replaces
the fmt preview and moves the plan's output out of the popup.

## Context

Phase 11 adds `tofu validate`, `tofu fmt` and a structured plan view, and
must make "plan, never apply" something the code enforces rather than a
promise. The phase file asks for a Tofu menu, which ADR 0017 removed, and
for shortcuts (⌥⌘V, ⌥⌘P) on actions that only live in a context menu,
where SwiftUI shows a shortcut but doesn't fire it.

## Decision

- **No apply, enforced.** `CommandGuard` (MeridianCore) refuses `tofu` and
  `terraform` with `apply` or `destroy` as the subcommand (after global
  options such as `-chdir`). `Exec.run` and `Exec.stream` check it before
  resolving the tool, and `TerminalStore.runInteractive` before typing a
  command. Tests run `Exec` with `tofu apply` against a fake `tofu` that
  leaves a marker (nothing may run), and scan `Sources/` for `"apply"` or
  `"destroy"` in an argument list (MeridianGit is exempt for `git apply`).
  The hand-off is *Copy Apply Command*, text the user runs themselves.
- **Validate** runs `tofu validate -json` in a root with the root's
  context. Exit 1 with a JSON report is a result, not a failure. Each
  diagnostic becomes a `Diagnostic` (columns converted from characters to
  UTF-16 with the file's line); diagnostics without a range go to the
  root's first `.tf` file at line 1. `ProblemsStore` now keeps problems
  per *origin* (`.editor` for live YAML/JSON checks, `.tofu`), so a `.tf`
  buffer's empty check never erases tofu's results, and tofu's stay until
  the root is validated again (open or not, as a linter's do in VS
  Code). Open buffers draw them through `Buffer.externalDiagnostics`.
  Entry points: the pane's context menu (*Validate <root>*), Format ›
  Validate for an OpenTofu file (its root; unsaved changes are saved
  first), and an optional validate-on-save setting (default off).
- **Fmt** is previewed, then applied. *Format…* runs `tofu fmt -check
  -diff -recursive`; its output (file name lines, then `--- old/`/`+++
  new/` hunks) is rewritten into git-style diffs and shown file by file in
  the existing inline diff view, in the editor area. *Apply Formatting…*
  asks with Cancel as the default, saves unsaved changes to those files,
  runs `tofu fmt -recursive`, reloads open buffers and checks again. An
  integration test applies the preview's hunks itself and compares with
  what `tofu fmt` wrote. Format Document (⇧⌘I) runs `.tf`, `.tofu` and
  `.tfvars` buffers through `tofu fmt -` as one undoable edit; format on
  save (`.tf`, default off) does the same before ⌘S writes.
- **Plan sheet**: root (when there are several), the window's workspace
  for the root (shown, not chosen: a plan never changes the folder's),
  *Refresh only*, *Destroy* with a red warning (mutually exclusive),
  `-target` lines and the root's `.tfvars` files (automatic ones shown,
  checked and disabled). It runs `tofu plan -input=false -out=<file>`
  through `Exec.stream` without `-no-color`; `ANSIText` turns tofu's SGR
  codes into coloured runs, batched ten times a second, the last 20,000
  lines kept. *Cancel* sends SIGINT and SIGTERM 10 s later
  (`ExecOptions.interruptGrace`), so tofu can release its state lock.
  *Run in Background* hides the sheet; the pane's line shows progress.
- **Plan files** go to a per-window folder in the temporary directory,
  mode 0700 (plans hold sensitive values in plain text), deleted when the
  window closes. *Save Plan…* copies one out (0600); only then is *Copy
  Apply Command* enabled: `cd <root> && [TF_WORKSPACE=… ]tofu apply
  <file>`, with the workspace prefix while the window views one.
- **Plan model** (MeridianTofu): `tofu show -json <file>` read whole into
  `TofuValue` (plans list changes only, so they stay small; states keep
  the lazy DOM). Actions: replace (either order, with
  create-before-destroy told apart), delete, update, create, read,
  forget, no-op (hidden). Output changes and `resource_drift` are their
  own sections. `TofuAttributeDiff` walks objects to their leaves, keeps
  lists of plain values as one row, walks lists of objects by index, and
  shows a block that appears or goes below the top level as one row.
  Rows carry known-after-apply, sensitivity (from `before_sensitive` /
  `after_sensitive`) and whether they are in `replace_paths`.
- **Plan view** in the editor area (where a diff or resource shows): a
  summary bar with sign *and* colour (`+3 ~2 ±1 −1`, create green, update
  blue, replace orange, destroy red), a red band and "destroys N,
  replaces N" when anything is destroyed; a list grouped by module (root
  first) or by action, destructive changes first in each group, tinted
  and labelled; outputs; "Changed Outside OpenTofu". The detail shows the
  reason tofu gave, the replacement order, moves and imports, and the
  attributes before → after in the diff view's colours, unchanged ones
  behind a link, sensitive ones as *(sensitive value)* until *Reveal* on
  that row.
- **Notification**: when a plan finishes or fails while Meridian is in the
  background, `Notifier` posts "Plan finished" (or "Plan failed") with
  "<project> · <root> (<workspace>): <summary or error>" (the workspace
  only when it isn't `default`).
- **No Tofu menu, no shortcuts for pane-only actions.** Validate,
  Format…, Plan…, Show Last Plan and Cancel Plan are in the OpenTofu
  pane's context menu. ⌥⌘V and ⌥⌘P are dropped rather than shown where
  they can't fire; Format › Validate and ⇧⌘I reach tofu from the menu bar.

## Consequences

- A plan's output scrolls in a SwiftUI list; very long refreshes keep only
  their last 20,000 lines (Copy Output copies those).
- tofu validate's problems can go stale while a file is edited, until the
  next validate (or save, with the setting on).
- After Cancel, tofu may still be releasing its lock for a few seconds;
  planning again at once can report the lock.
- Hunk staging (Phase 12) can use `git apply`: the guard and the source
  scan are about tofu only.
