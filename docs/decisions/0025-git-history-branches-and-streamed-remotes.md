# ADR 0025: Git history, branches and streamed remote commands

**Status:** Accepted (2026-12-14). Phase 07. Amends the sync item of
[ADR 0013](0013-status-bar-sync-and-blame-line.md) and the sync popup of
[ADR 0024](0024-git-service-and-status-bar-git-popups.md).

## Context

Phase 07 adds history, commit detail, branch management and fetch, pull
and push with progress. The window has one side pane and no Git menu
(ADR 0007, ADR 0017), so these need a place inside the Source Control
pane. Until now, sync ran in a terminal tab so git could ask for
credentials, which took over the side pane for every pull.

## Decision

- **Three views in the Git pane.** Under the branch line, small text tabs
  (Changes · History · Branches, the one showing on the selected-tab
  wash) switch what the pane shows. Changes keeps the commit box. There
  is no new pane, menu or toolbar.
- **History** pages `git log` 200 commits at a time in git's default
  order (no `--topo-order` or `--graph`, which walk the whole history
  first), with NUL-terminated fields (`GitLog`). The rows are an AppKit
  table (ADR 0005), two lines each; the next page loads when a row near
  the end is drawn. A filter matches message (`--grep`), author
  (`--author`), both as plain case-insensitive text, or a path.
  Incoming and outgoing commits (`HEAD..@{u}`, `@{u}..HEAD`) are listed
  above the log, under headers, when there are any.
- **Commit detail** shows in the editor area, as the diff does (ADR 0024):
  header, message, author and committer, clickable parents, refs and the
  changed files (`git diff-tree` against the first parent, so a merge
  shows what it brought in). A file opens the inline diff; closing it
  returns to the commit. Esc or choosing a tab closes both.
- **Branches** lists local branches then each remote's, with a filter.
  Switching with changes to tracked files asks: Stash and Switch (a
  stash with a message saying why), Bring Changes (git still refuses if
  they'd be overwritten), or Cancel. Delete uses an alert when the
  branch is merged into `HEAD` or its upstream, and a typed name when it
  isn't (ARCHITECTURE §3). Set Upstream offers remote branches of the
  same name, Other… and Unset. New Branch from Here… starts a branch at a
  commit or branch.
- **The branch popup** gains Show History and Switch Branch… (the
  Branches view with its filter focused); its branch list is now "Recent
  Branches".
- **Remote commands stream.** Fetch (`--prune`), Pull (`--ff-only`, or
  `--rebase` from Settings › General › Git) and Push (`--set-upstream`
  on a branch's first push) run through `Exec.stream` with `--progress`.
  The pane shows git's phase and a bar while it reports a percentage,
  with a cancel button; the status bar's sync item shows a spinner.
  `Exec`'s line splitter now ends a line at a lone carriage return, so
  each progress update arrives as it happens.
- **Credentials.** These run with `GIT_TERMINAL_PROMPT=0` (ADR 0004), so
  a prompt fails at once. When git's output says it needed credentials,
  the failure offers Retry in Terminal, which runs the same command
  through `TerminalStore.runInteractive`.
- **Notifications** (`MeridianCore.Notifier`) say when a fetch, pull or
  push finished or failed while Meridian was in the background, if
  Settings › General allows it.

## Consequences

- A sync no longer opens a terminal tab; only an authentication failure
  does, on request.
- History with a filter or after `--skip` still costs git a walk over the
  skipped commits; at about 10 ms per page on 100k commits that is fine.
- Stashes made when switching aren't popped automatically and have no UI
  yet (stash UI is out of scope for Phase 07).
- There is no commit graph; the order is git's default (by date along
  parents).
