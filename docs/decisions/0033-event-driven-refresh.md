# ADR 0033: Refresh on events, never on activation or a timer

**Status:** Accepted (2026-12-15, Phase 13). Changes when the window
refreshes git, OpenTofu roots, `.meridian.toml` and the YAML/JSON problem
scan, how terminal tabs learn their foreground program, and how `Exec`
finds tools at launch.

## Context

ARCHITECTURE §1 promises "idle cost ≈ 0: no polling", and §5 an idle CPU
of ~0% and a launch to a usable window in < 150 ms warm. Phase 13's
measurements found the app close, but with five habits that cost energy or
responsiveness:

- **Every app activation** (each Command-Tab back), each window reloaded
  its config, ran 3 git commands, walked the project for OpenTofu roots
  and re-read and parsed up to 2,000 YAML and JSON files. With several
  windows open, that is several times per switch.
- **Every batch of file changes** (a save, a build, a checkout) re-read and
  parsed every YAML and JSON file, after rebuilding the file index with
  `git ls-files`.
- **Every git refresh** ran `git status`, `git remote` and `git log -1`,
  and built the badges and Changes rows on the main actor: a 49 ms stall
  with 10,000 changed files.
- **Terminal tabs** checked their foreground program once a second, from
  the first tab until the window closed, active or not. AppKit's AutoFill
  heuristics also re-ran about once a second while a terminal had focus.
- **At launch**, every command (the file tree's first git calls included)
  waited for the login-shell `PATH` capture, which runs the user's shell
  profile.

## Decision

- **Activation re-reads nothing.** The window's two FSEvents streams (the
  work tree, and the git folder) already see changes made in other apps
  as they happen, and keep running while the app is in the background.
  Becoming active only checks `.meridian.toml`'s modification date (one
  `stat`), for volumes where FSEvents is unreliable; the root row's
  Refresh covers the rest.
- **Changes are handled where they happened.**
  - (Removed by [ADR 0038](0038-focused-file-problems-and-syntax-checks.md).)
    The problem scan keeps each file's result with its size and
    modification date (`FileScanCache`). A batch of changed folders
    re-checks only the YAML and JSON files directly in them; a whole-project
    scan (opening, Refresh, coalesced events) re-reads only files whose
    size or date changed. Scans never overlap: calls while one waits or
    runs merge into one more.
  - OpenTofu roots are looked for again, a second after the last change,
    only when a change can affect them (`TofuDetection.mayAffectRoots`: a
    folder with `.tf`/`.tofu` files, a known root, a root gone missing, or
    `.terraform`).
  - `.meridian.toml` is re-read when the project folder changes and its
    date moved.
- **Git refreshes run `git status` alone** unless the tip commit or the git
  config changed; then the last commit and remote list are read again.
  Badges and Changes rows are built off the main actor.
- **Terminal tabs check their foreground on events:** Return, Control-C
  and Control-Z (an app-local key monitor that exists only while there are
  tabs), a paste, text typed by the command palette, and each prompt's
  OSC 7 report; and right before the "something is running" questions.
  A check 120 ms after the key and another at 1 s cover slow starts.
- **AppKit's AutoFill heuristics are off** (`NSAutoFillHeuristicControllerEnabled`
  registered as false). Meridian has no forms and already removed AutoFill
  from its menus. The code editor also turns off the text checker, inline
  predictions and Writing Tools, which ran after every edit.
- **`Exec` remembers the login-shell `PATH`** in `login-path.txt` and uses
  it at once; the fresh capture replaces it in the background (and cached
  tool paths start over if it differs). Settings › Tools › Reload still
  waits for a fresh capture.
- **Background tabs are linted later.** A restored tab that isn't showing
  is linted when it is selected, or after 3 s, one at a time, so a window
  with many tabs starts one linter at launch, not one per tab.

## Consequences

- Measured on the same machine (docs/PERFORMANCE.md): no subprocess and no
  file reads on Command-Tab; idle CPU with a terminal tab open from ~0.1%
  (a wakeup a second) to ~0%; 10,000 changed files reach the badges in
  about half the time, with the longest main-actor stall down from 49 ms
  to about 20 ms.
- A change FSEvents never reports (some network volumes) shows only after
  the root row's Refresh, as for the file tree already.
- A program started without a key press in the terminal (a shell
  `PROMPT_COMMAND` job, `exec` from a script) shows in the tab title at the
  next key, prompt or close question rather than within a second.
- The first commands after launch may use a `PATH` from the previous
  launch for a moment: a tool installed since then is found once the
  capture finishes (well under a second for most profiles).
