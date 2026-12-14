# ADR 0024: Git service, diff in the editor area, and Git popups in the status bar

**Status:** Accepted (2026-12-14). Phase 06. Amends the sync item of
[ADR 0013](0013-status-bar-sync-and-blame-line.md) and extends the popup of
[ADR 0022](0022-status-bar-popups.md).

## Context

Phase 06 brings status, staging, commit and the inline diff. The user also
asked for the status bar's Git items to show real data, and for popups from
them that show more and offer Git actions such as creating and switching
branches. Branch switching was planned for Phase 07.

## Decision

- **`GitService` lives in MeridianGit**, an actor that runs git through
  `Exec` with the window's `ExecutionContext`. MeridianGit now depends on
  MeridianCore; Core is the base library, not a feature library, so feature
  libraries still never import each other. This lets the integration tests
  drive real temporary repositories.
- **One status call feeds everything.** `git status --porcelain=v2 -z
  --branch` (`GIT_OPTIONAL_LOCKS=0`) gives the Changes view, the Files
  tree's badges (`GitBadges`, folders rolled up) and the status bar's
  branch marks and sync counts; the separate `for-each-ref` call for sync
  is gone. It runs when the window opens (the status bar needs it at
  once), on FSEvents from the work tree (the Files tree's stream, through
  `FilesStore.onChange`) and the git folder, and after Meridian's own git
  calls. While one read runs, further requests collapse into one more.
- **Branch item** shows `*` (changes), `+` (staged) and `!` (conflicts)
  after the name, as VS Code does. A click opens the **branch popup**:
  info rows (branch and upstream, last commit and its age, change
  counts), then Show Source Control, Commit… and New Branch…, then the
  newest twelve local branches to switch to and up to six remote branches
  with no local branch yet. The branch list is read just before the popup
  opens. Switch Branch… in the pane's menu and the pane's branch line open
  the same popup.
- **Sync item** opens the **sync popup** instead of a confirmation dialog:
  the upstream and counts "as of the last fetch", then Sync, Pull, Push
  and Fetch (or Publish Branch). Choosing a row is the go-ahead. These
  still run in a terminal tab, where git can ask for credentials.
- **Popup rows.** `StatusMenuItem` gains a right-hand `detail` and an
  `info` kind that reports without being chosen or highlighted, so
  popups show data in the approved look. `StatusMenuButton` can finish
  async work (`prepare`) before opening and can share an anchor.
- **New Branch** is a small alert with a name field, checked against git's
  ref-name rules as it is typed; it creates the branch at `HEAD` and
  switches to it, keeping local changes. Switching relies on git's own
  refusal when local changes would be overwritten; Phase 07 adds its
  dirty-tree checks.
- **The diff shows in the editor area**, in place of the selected tab, with
  its own header (file, Unstaged / Staged / vs HEAD, previous and next
  change, close). Choosing a tab, opening a file or Esc closes it. It is
  not a tab, so diffs don't pile up in the title bar.
- **Folded regions** are the unchanged stretches between git's hunks, shown
  as one "⋯ N unchanged lines" row with git's section name. They can't be
  expanded yet.
- **Gutter markers** come from `git diff -U0 HEAD` on the saved file. They
  are read again on save and when the status changes, not on every key.

## Consequences

- Branch switching and creating arrive in Phase 06, ahead of Phase 07,
  which keeps the history view, branch deletion, dirty-tree checks and
  streamed remote commands.
- Opening a window runs `git status` (plus `git remote` and `git log -1`),
  not only `rev-parse`: the status bar's items need them.
- A long line of unsaved edits shows stale gutter markers until it is saved.
