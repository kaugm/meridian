# Phase 07: Git history, branches, remotes

**Goal:** browse history, manage branches, and sync with remotes, with
progress and safe defaults.

**Depends on:** 06

## Scope

**In:** History view, commit detail, Branches view, branch switching,
creation and deletion, fetch/pull/push with progress, incoming/outgoing,
auth fallback to the terminal, and notifications for long operations.

**Out:** rebase, merge-conflict resolution UI, stash UI (candidates for
later), force push.

## Tasks

- [x] History: `git log --format=<NUL-delimited fields> --max-count=200
      --skip=N`, paged on scroll; filter by message, author or path (the
      current file from the editor's context menu: "Show File History").
- [x] Commit detail: header (hash with copy, author, date, parents,
      message) and a changed-file list opening the inline diff
      (`git show`).
- [x] Branches: local and remote lists, current marked, upstream and
      ahead/behind; Switch (refuses or offers stash when dirty), Create
      from current or selected commit, Delete (confirm; typed confirm if
      unmerged), Set Upstream.
- [x] Branch menu on the Git pane's branch line: recent branches, Switch…,
      New Branch….
- [x] Remote: Fetch / Pull (ff-only by default; setting for rebase) /
      Push (sets upstream on first push); streamed progress in the Git
      pane; cancellable.
- [x] Incoming/outgoing: counts in the Git pane plus lists from
      `git log @{u}..HEAD` and `HEAD..@{u}` after fetch. The status bar
      already shows ahead/behind and syncs in a terminal tab (ADR 0013);
      move its sync onto this phase's streamed remote commands.
- [x] Auth: with `GIT_TERMINAL_PROMPT=0`, auth failures offer "Retry in
      Terminal", which reruns the command through
      `TerminalStore.runInteractive` (needs 05; hidden if 05 isn't done).
- [x] Notifications (`MeridianCore/Notifier`) for push/pull/fetch finishing
      or failing while Meridian is in the background.
- [x] Tests: log format parser, branch list parser, and integration with a
      local bare remote.

## Acceptance criteria

- [ ] History of a repo with 100k commits opens instantly and scrolls
      smoothly.
- [ ] Branch switch, create and delete work, with the guards described.
- [ ] Fetch/pull/push against a real remote show progress, and errors are
      readable.

## Notes

- The Git pane switches between Changes, History and Branches under its
  branch line (ADR 0025). Commit detail shows in the editor area, like
  the diff; a commit's file diff closes back to the commit.
- A page of history from a synthetic 100k-commit repository takes about
  10 ms (`git log --max-count=200`, also with `--skip=50000` and with a
  filter); the acceptance boxes wait for a check in the app.
- Switching with changes to tracked files offers Stash and Switch or Bring
  Changes; git still refuses when they'd be overwritten. Stashes are not
  popped automatically (no stash UI yet).
- Commit detail and per-file diffs compare against the first parent, so a
  merge shows what it brought into the branch.

## Kickoff prompt

```
We're starting Phase 07 of Meridian. Read CLAUDE.md, docs/ARCHITECTURE.md
(§3, §4 Git) and docs/phases/07-git-history.md. Propose a short plan, then
implement. Tick boxes in the phase file, keep the build warning-free, add
the listed tests (including against a local bare remote), and give me a
manual test checklist. Don't commit until I ask.
```
