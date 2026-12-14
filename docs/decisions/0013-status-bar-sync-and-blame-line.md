# ADR 0013: VS Code's status bar layout, sync item and a blame line

**Status:** Accepted (2026-12-13). Amends the status bar in
[ADR 0007](0007-single-side-pane.md) and the title bar padding in
[ADR 0012](0012-title-bar-height-and-dividers.md).

## Context

The user asked for the status bar to follow VS Code more closely: Git
branch, sync status ("↑ 2 ↓ 0", click to sync) and error and warning
counts on the left; the caret and the AWS profile moved to the right; who
last edited the caret's line moved out of the status bar to just above the
editor's first line, smaller and fainter than the code. They also asked
for more horizontal padding in the title bar.

## Decision

- **Layout.** Left: branch, sync item, problem counts. Right: file path,
  `Ln, Col` (and selection, large-file notice), language and format menus,
  AWS profile, then the pane controls.
- **Sync item.** `GitStore` reads `git for-each-ref` for the branch's
  upstream and `[ahead N, behind M]` (`GitSync`, in MeridianGit), on start
  and 300 ms after the git folder changes. Counts are as of the last fetch:
  Meridian does not fetch in the background. A click asks first (it talks
  to the remote), then runs `git pull --ff-only` and, with commits to send,
  `git push`, through `TerminalStore.runInteractive`, so git can ask for
  credentials (ADR 0004). A branch with no upstream, or whose upstream is
  gone, shows a cloud and publishes with `git push --set-upstream`. Nothing
  shows when detached, before the first commit, or in a repository with no
  remote. Phase 07 later moves sync onto its streamed remote commands.
- **Problem counts.** `ProblemsStore` holds error and warning counts; the
  status bar always shows them, at zero until Phase 08's diagnostics
  pipeline and Phase 11's `tofu validate` fill it and add the Problems
  popover.
- **Blame line.** `BlameHeader` is a strip above the editor, lined up with
  the code by `CodeEditorView.textLeadingOffset`, in the editor font 1.5
  points smaller and the line-number colour. It does not scroll, so it
  stays in sight wherever the caret is, and it keeps its height while
  loading and for untracked files ("Not committed yet") so the text never
  jumps.
- **Title bar padding.** 100 points before the first tab (after the
  traffic lights), 16 after the last and in full screen; the pane title
  row uses 16 on both sides (10 before the terminal switcher's wash).

## Consequences

- The sync item can read "↓ 0" while the remote has new commits, until a
  sync or a fetch in the terminal; VS Code's periodic auto-fetch is left
  out to avoid background network use and credential prompts.
- A sync opens a terminal tab, which takes the side pane while it runs.
