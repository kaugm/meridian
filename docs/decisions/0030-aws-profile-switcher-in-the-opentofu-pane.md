# ADR 0030: AWS profile switcher in the OpenTofu pane

**Status:** Accepted (2026-12-14). Gives the window's AWS profile
([ADR 0004](0004-scoped-context.md)) the home
[ADR 0017](0017-scrolling-blame-and-no-aws-pane.md) left open. Takes
the profile reader and "select profile" from Phase 09, which was
otherwise skipped.

## Context

Since ADR 0017 there is no AWS pane, menu or status bar item, so the
profile a window's commands use could only be set in `.meridian.toml`.
OpenTofu is what needs it most: the state backend and providers read
`AWS_PROFILE`. The user asked for the profile, and a way to switch it,
next to the OpenTofu workspace switcher.

## Decision

- **Where.** The OpenTofu pane's workspace line ends in
  `☁ profile ⌄`, beside the workspace's `◇ name ⌄`, in the same style.
  It shows the profile this window's commands use: the one chosen for
  the window (in orange, as a viewed workspace is), else
  `.meridian.toml`'s `[aws] profile`, else `AWS_PROFILE` in Meridian's
  own environment, else `default`.
- **The menu** lists the profiles in `~/.aws/config` (`[default]`,
  `[profile x]`, with their `region`) and the section names in
  `~/.aws/credentials`, honouring `AWS_CONFIG_FILE` and
  `AWS_SHARED_CREDENTIALS_FILE` (`MeridianAWS.AWSProfiles`). The files
  are read again each time the menu opens. Once a profile was chosen,
  **Use Project Default** clears the choice. No secret is read: only
  section names and `region`.
- **Choosing** sets `ProjectState.awsProfile`, so the window's
  `ExecutionContext` sets `AWS_PROFILE` (and drops credential variables)
  for every tofu command Meridian runs, `tofu init` in a terminal tab
  included. The OpenTofu store drops the states and workspace lists it
  read with the old profile and reads the shown root's again. Running
  terminal tabs keep their profile and show as stale, as before.

## Consequences

- The profile is visible only while the OpenTofu pane shows; projects
  without OpenTofu set it in `.meridian.toml`.
- ⌥⌘A (Switch Profile…) is still a disabled placeholder; identity, SSO
  expiry and re-login remain for a later phase.
