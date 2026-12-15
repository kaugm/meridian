# Phase 13: Hardening and performance

**Goal:** meet every performance budget, close edge cases, and polish the
app for daily use.

**Depends on:** all previous phases

## Tasks

- [ ] Profile with Instruments against ARCHITECTURE §5 on a real monorepo
      and a large state; fix regressions; record the numbers in
      `docs/PERFORMANCE.md`.
      *Measured without Instruments (no Xcode) using the benchmarks,
      `top` and the logs; numbers and fixes in `docs/PERFORMANCE.md` and
      ADR 0033 (`--benchmark-budgets` added for the 5k state and 10k git
      status). Every budget is met except launch (warm ~350–490 ms to
      the first tree row, budget 150 ms): needs Instruments, see
      PERFORMANCE.md › Not met.*
- [x] Idle audit: no timers or polling with a window idle (Activity
      Monitor energy impact ≈ 0); FSEvents stops for closed windows.
      *Terminal foreground poll replaced by key/prompt events; AutoFill
      heuristics off; activation re-reads nothing; closing a window now
      also stops the linters (ADR 0033). Idle 0.01% CPU, 0 wakeups/s,
      with or without a terminal tab. Builds in git-ignored folders start no
      git commands; closed tabs free their memory; recovery snapshots
      keep text out of JSON and write large files at most once a minute;
      YAML/JSON checks run one at a time, paced by their cost; linters
      skip files over 1 MB (ADR 0031) (PERFORMANCE.md, before and
      after).*
- [ ] Failure audit: git, tofu and aws missing or old versions;
      unreadable folders; detached HEAD; submodules; worktrees; LFS
      pointers; bare repos; symlink loops; files that disappear mid-load.
- [ ] Safety audit: every destructive action has the right confirmation
      level; secrets review (ADR 0004); no apply path (11's guard test).
- [ ] Accessibility: VoiceOver labels on icon-only buttons, states never
      conveyed by color alone, Dynamic Type for sidebar and lists where
      supported, full keyboard access.
- [ ] Menu audit: every action is reachable from a menu, shortcuts are
      unique and shown, and help tags exist on title bar and pane buttons.
- [ ] Session restore: windows, tabs, panel sizes and sidebar mode reopen
      after relaunch.
- [ ] Real app icon; About window (version, copyright); `README.md` with
      screenshots and shortcuts table.

## Acceptance criteria

- [ ] All budgets met, or a documented reason why not.
- [ ] A week of daily use without data loss or a hung UI.

## Kickoff prompt

```
We're starting Phase 13 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md,
docs/ARCHITECTURE.md (§5) and docs/phases/13-hardening.md. Start by
measuring against the budgets and listing gaps, and show me that list before
fixing anything. Tick boxes in the phase file as we go. Don't commit until I
ask.
```
