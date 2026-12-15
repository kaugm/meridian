# Performance

The budgets are in [ARCHITECTURE §5](ARCHITECTURE.md#5-performance-budget).
This file records what was measured against them, how, and what is still
missing. Update it when a change moves a number.

## How to measure

Instruments needs Xcode; with only the Command Line Tools, these are the
tools:

| What | How |
|---|---|
| File tree (10k folder, scrolling, FSEvents) | `Meridian --benchmark-file-tree out.json` |
| Editor (5 MB / 50 MB typing, recovery) | `Meridian --benchmark-editor out.json` |
| Terminal (shells, foreground, vim) | `Meridian --benchmark-terminal out.json` |
| 5k-resource state, git status with 10k changes | `Meridian --benchmark-budgets out.json` |
| Launch | `LaunchTiming` lines in the unified log (below) |
| Idle CPU, wakeups, memory | `top -pid <pid> -stats cpu,idlew,power,mem` over 30 s, a window open and untouched |
| Memory with large files, and that closing gives it back | `--benchmark-budgets`, its `memory` section (`phys_footprint`, as Activity Monitor shows it) |
| What still holds a closed buffer | `heap <pid>` for counts, then `leaks <pid> --traceTree=<address>` |
| Churn in ignored folders (a build) | `Exec`'s debug lines while a script writes into `node_modules` |
| Commands run | `Exec`'s debug lines: `log stream --level debug --predicate 'subsystem == "dev.meridian.app" AND category == "exec"'` |

Launch milestones, in milliseconds since the process started:

```sh
log stream --level info --predicate 'subsystem == "dev.meridian.app" AND category == "launch"'
# then, in another terminal:
open -n build/Meridian.app --args --project ~/some/project
```

`window` is the project window's first appearance, `first file row` its
file tree's first row (the window is usable).

Scrolling needs a display: with the screen locked the display link never
fires and the file tree benchmark reports `scrollFrames: 0`.

## Results

Release build, MacBook (Apple silicon), macOS 26.6.2, 2026-12-15, **on
battery**. A test project of 394 files (`andesrush`) for idle and launch.

| Budget | Target | Measured | |
|---|---|---|---|
| Launch to usable window, warm | < 150 ms | window 250–345 ms, first row 350–490 ms | **not met** |
| Launch to usable window, cold | < 400 ms | first launch after a rebuild: ~1,050 ms (includes the new signature's check) | **not met** |
| Idle CPU, no terminal | ~0% | 0.01%, 0 wakeups/s | met |
| Idle CPU, a terminal tab open | ~0% | ~0% (0.03 s CPU in 10 s, sampling included) | met |
| Idle memory, no files open | < 120 MB | 76 MB | met |
| 10k-entry folder, first rows | < 100 ms | 73–83 ms | met |
| 10k-entry folder, scrolling | 60 fps | 59.8 fps, 1 long frame in 360 | met |
| Typing in a 5 MB YAML | no visible latency | median 6–7 ms, p95 7–12 ms, worst 20 ms | met |
| 5k-resource state | tree < 1 s after `show -json` | parse and index 15–16 ms, first level 0.15 ms, attribute search 8 ms | met |
| Git status, 10k changed files | never blocks the UI | badges after 130–210 ms; longest main-actor stall 21–24 ms, none over 50 ms | met |

### Phase 13 changes, before and after

[ADR 0033](decisions/0033-event-driven-refresh.md) has the reasons.

| | Before | After |
|---|---|---|
| Command-Tab back to a window | 3 git commands, a walk for OpenTofu roots, up to 2,000 YAML/JSON files parsed, per window | one `stat` |
| Saving a YAML file | every YAML/JSON file in the project parsed, after `git ls-files` | that file's folder checked; one parse |
| Git refresh after an edit | `status`, `remote`, `log -1` | `status` |
| 10k changed files to badges | 236 ms, 48.7 ms main-actor stall | 129 ms, 21 ms stall (same run conditions) |
| Idle terminal tab | a wakeup a second (foreground poll), plus AutoFill heuristics a second | none |
| Idle memory, no files open | 87 MB | 76 MB |
| Commands at launch | waited for the login shell's profile | use the remembered `PATH` |
| Linters at launch | one run per restored tab | the visible tab; others after 3 s, one at a time |
| A build writing into `node_modules` (20 files/s for 15 s) | 236 git commands, 0.5 s CPU | none, 0.08 s CPU; a tracked edit still runs 2 |
| Closing a tab | its text and editor stayed in memory (the shared blame header held the buffer) | freed |
| Editing a 50 MB log (recovery snapshot) | +180 MB at peak (JSON-escaped copy), rewritten every 2 s pause | +0–10 MB; written at most once a minute |
| Footprint after opening and closing a 5 MB and a 50 MB file | 440 MB | 182 MB |
| A new terminal tab, Meridian launch | 4 scripts and `login-path.txt` rewritten | written only when changed |
| Typing in a 5 MB YAML file in bursts (10 bursts, 0.5 s pauses) | 23 s of app CPU: a 1 s, 90 MB YAML check per pause, overlapping | 3.8 s: one check at a time, after a pause of 3× the last check |
| yamllint on a 5 MB YAML file | 31 s CPU and 280 MB, then the 30 s timeout, at open and per pause | not run (over 1 MB); up to 256 KB it follows typing |
| Undo back to the saved text | a full copy of every open file's saved text | a 32-byte digest (10 ms to check 5 MB, only when the length matches) |

### Memory

From `--benchmark-budgets` (MB, `phys_footprint`; baselines vary by
±15 MB between runs): a window with no files 46–84; with a 5 MB YAML file
open 128–156; plus a 50 MB log 224–240; after editing the log 150–170;
after closing both 145–163, and the closed editors are freed. Freed memory isn't all
handed back: the allocator keeps freed pages for reuse, and
`malloc_zone_pressure_relief` returned nothing, so the footprint stays near
its high-water mark until macOS asks for memory back. Keeping the peak
low is what counts.

## Not met: launch

A warm launch spends its time before any project code runs:

| From process start | |
|---|---|
| 0–40 ms | dyld and runtime set-up |
| 40–145 ms | SwiftUI and AppKit set-up up to `applicationWillFinishLaunching` |
| 145–260 ms | with `--project` or a plain launch: the Welcome window is built, then dismissed (launches through `mrd`'s URL skip it) |
| 260–330 ms | the project window |
| 330–490 ms | the file tree's first rows (folder listing and the git ignore query, now run side by side) |

Next steps, which need Instruments (Xcode) to do well:

1. Find what SwiftUI does between `App.init` and finishing launching
   (scene and menu building is the likely bulk).
2. Don't build the Welcome window when a project will open
   (`defaultLaunchBehavior`), without breaking the `openWindow` hand-off
   in `AppModel.register`.
3. Show the tree's first rows before git's ignore rules arrive, if the
   flash of ignored folders can be avoided.

A 5 MB YAML tab, measured part by part in fresh processes (MB settled /
peak over a window with no tab): the plain text tab (text storage, layout,
line index) +34 / +34; tree-sitter's syntax tree +31, kept for
incremental highlighting; the YAML check (Yams builds the whole document)
+5 / +90 for about a second. The check's peak sets the high-water mark
once on open. Left as is: the tree is what makes highlighting cheap
while typing, and skipping the check on open would drop a feature.

Still to look at (memory): terminal scrollback is 10,000 lines a tab.

These numbers were taken on battery with the screen locked; repeat them
on power with the screen on before judging the budget.
