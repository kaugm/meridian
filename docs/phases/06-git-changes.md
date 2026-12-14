# Phase 06: Git changes, staging, commit, inline diff

**Goal:** the core Git workflow: see changes, stage and unstage files,
read clear inline diffs, and commit.

**Depends on:** 04 (the diff view uses highlighting)

## Scope

**In:** `MeridianGit` service and parsers, `GitStore`, file tree badges,
the Git pane's branch line, the Git sidebar Changes view, file-level
stage/unstage/discard, the commit box, the inline diff view with
word-level changes, and editor "Compare" (from 03).

**Out:** history, branches, remotes (07); hunks and side-by-side (12).

## Tasks

- [x] Repo detection (`git rev-parse --show-toplevel --git-dir`); a
      non-repo state with an "Initialize Repository" button (confirmed).
- [x] Status: `git status --porcelain=v2 -z --branch` parser (ordinary,
      renamed/copied, unmerged, untracked, ignored), `GIT_OPTIONAL_LOCKS=0`,
      coalesced refresh from FSEvents and after Meridian's own git calls.
- [x] Badges in the Files tree with folder roll-up; the branch line at the
      top of the Git pane shows ahead/behind (no toolbar items, ADR 0006).
- [x] Changes view: Staged / Unstaged / Untracked / Conflicts sections;
      hover buttons and context menus (Stage, Unstage, Discard, Open File,
      Open Diff, Reveal); multi-select; Stage All / Unstage All.
- [x] Discard: confirmation alert per file; a typed confirmation for
      "Discard All"; untracked files go to Trash, not `rm`.
- [x] Diff: parse `git diff --no-color --no-ext-diff` (unstaged), `--cached`
      (staged) and `HEAD`, including renames, binary files, mode changes
      and no-newline markers. Word-level diff for paired removed/added
      runs.
- [x] Inline diff view (read-only TextKit 2): old/new line-number gutter,
      added/removed/modified styling distinct in light and dark, word
      highlights, syntax highlighting, collapsed unchanged regions, and
      next/previous change (Cmd-Option-Down/Up). Mode picker: Unstaged /
      Staged / vs HEAD.
- [x] Commit box: summary + body, a character guide at 50/72, an Amend
      toggle (loads the last message), Commit (Cmd-Return), disabled with no
      staged changes. Hooks run; their output appears in `CommandFailure`
      on error.
- [x] Editor gutter git markers (added, modified, deleted) for open files.
- [x] Editor conflict banner "Compare" opens the diff of the buffer vs
      disk.
- [x] Tests: porcelain v2 fixtures, diff parser fixtures (renames, binary,
      no-newline), word diff, and integration tests in temp repos for
      stage/unstage/commit/discard.

## Acceptance criteria

- [ ] In a 10k-file repo, status refresh never blocks typing or scrolling.
- [x] Added, removed, modified, untracked, staged and unstaged states are
      all visually distinct and labeled (not by color alone).
- [ ] The full loop (edit, see the diff, stage, commit) works by mouse
      only and by keyboard only.

## Notes

- Collapsed unchanged regions are the gaps between git's hunks, shown as
  one "⋯ N unchanged lines" row; expanding them is left for later.
- Branch switching and New Branch came forward from Phase 07, in the
  status bar's branch popup (ADR 0024).

## Kickoff prompt

```
We're starting Phase 06 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md
(Git), docs/ARCHITECTURE.md (§3, §4 Git) and docs/phases/06-git-changes.md.
Propose a short plan, then implement. Parsers come first, with fixture
tests. Tick boxes in the phase file, keep the build warning-free, and give
me a manual test checklist. Don't commit until I ask.
```
