# Phase 13: Hardening and performance

**Goal:** meet every performance budget, close edge cases, and polish the
app for daily use.

**Depends on:** all previous phases

## Tasks

- [ ] Profile with Instruments against ARCHITECTURE §5 on a real monorepo
      and a large state; fix regressions; record the numbers in
      `docs/PERFORMANCE.md`.
- [ ] Idle audit: no timers or polling with a window idle (Activity
      Monitor energy impact ≈ 0); FSEvents stops for closed windows.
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
