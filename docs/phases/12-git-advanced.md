# Phase 12: Git hunk staging and side-by-side diff

**Goal:** finer-grained staging and a second diff layout, deferred from 06
by decision.

**Depends on:** 07

## Scope

**In:** the patch builder, stage/unstage/discard **hunk**, the
side-by-side diff view with synchronized scrolling, and a layout toggle.

**Out:** line-level staging (not planned; revisit only if asked).

## Tasks

- [ ] Patch builder in `MeridianGit`: from a parsed diff and a set of
      selected hunks, build a valid patch (with recounted headers);
      unstage via `git apply --cached --reverse`; discard via
      `git apply --reverse` on the worktree (confirmed).
- [ ] Hunk controls in the inline diff: a header strip per hunk with
      Stage / Unstage / Discard buttons, a context menu, and keyboard
      (move between hunks, `S`/`U` when the diff has focus and no text
      selection; also menu items with standard shortcuts).
- [ ] Partial-stage states: a file that's both staged and unstaged shows
      in both sections; diffs update immediately after each operation.
- [ ] Side-by-side view: two TextKit 2 panes with aligned rows (filler
      lines), synchronized vertical scroll, word highlights on both sides,
      and a shared gutter style; a toggle in the diff toolbar (Inline /
      Side by Side) persisted per window.
- [ ] Tests: patch builder round trips in temp repos (first/middle/last
      hunk, adjacent hunks, no-newline-at-EOF, CRLF files, renamed files);
      side-by-side row alignment.

## Acceptance criteria

- [ ] Staging any single hunk produces exactly the result `git add -p`
      would.
- [ ] Discarding a hunk asks for confirmation and affects only that hunk.
- [ ] Side-by-side is readable on a 1440-wide window and scrolls in sync.

## Kickoff prompt

```
We're starting Phase 12 of Meridian. Read CLAUDE.md, docs/ARCHITECTURE.md
(§4 Git) and docs/phases/12-git-advanced.md. Propose a short plan, then
implement. Build the patch builder test-first against real git in temp
repos. Tick boxes in the phase file, keep the build warning-free, and give
me a manual test checklist. Don't commit until I ask.
```
