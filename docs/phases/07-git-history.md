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

- [ ] History: `git log --format=<NUL-delimited fields> --max-count=200
      --skip=N`, paged on scroll; filter by message, author or path (the
      current file from the editor's context menu: "Show File History").
- [ ] Commit detail: header (hash with copy, author, date, parents,
      message) and a changed-file list opening the inline diff
      (`git show`).
- [ ] Branches: local and remote lists, current marked, upstream and
      ahead/behind; Switch (refuses or offers stash when dirty), Create
      from current or selected commit, Delete (confirm; typed confirm if
      unmerged), Set Upstream.
- [ ] Branch menu on the Git pane's branch line: recent branches, Switch…,
      New Branch….
- [ ] Remote: Fetch / Pull (ff-only by default; setting for rebase) /
      Push (sets upstream on first push); streamed progress in the Git
      pane; cancellable.
- [ ] Incoming/outgoing: counts in the Git pane plus lists from
      `git log @{u}..HEAD` and `HEAD..@{u}` after fetch. The status bar
      already shows ahead/behind and syncs in a terminal tab (ADR 0013);
      move its sync onto this phase's streamed remote commands.
- [ ] Auth: with `GIT_TERMINAL_PROMPT=0`, auth failures offer "Retry in
      Terminal", which reruns the command through
      `TerminalStore.runInteractive` (needs 05; hidden if 05 isn't done).
- [ ] Notifications (`MeridianCore/Notifier`) for push/pull/fetch finishing
      or failing while Meridian is in the background.
- [ ] Tests: log format parser, branch list parser, and integration with a
      local bare remote.

## Acceptance criteria

- [ ] History of a repo with 100k commits opens instantly and scrolls
      smoothly.
- [ ] Branch switch, create and delete work, with the guards described.
- [ ] Fetch/pull/push against a real remote show progress, and errors are
      readable.

## Kickoff prompt

```
We're starting Phase 07 of Meridian. Read CLAUDE.md, docs/ARCHITECTURE.md
(§3, §4 Git) and docs/phases/07-git-history.md. Propose a short plan, then
implement. Tick boxes in the phase file, keep the build warning-free, add
the listed tests (including against a local bare remote), and give me a
manual test checklist. Don't commit until I ask.
```
