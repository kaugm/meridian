# Phase 09: AWS profiles

**Goal:** choose an AWS profile per project, see who you are and when it
expires, and re-login easily, all scoped to Meridian's own processes.

**Depends on:** 05 (SSO login runs in a terminal tab)

## Scope

**In:** `MeridianAWS` (INI reader, profile model, STS, SSO expiry), the AWS
sidebar mode with its profile line, per-project persistence, the
`ExecutionContext` update and stale terminals, and expiry notifications.
No menu bar extra (REQUIREMENTS).

> **Changed by [ADR 0017](../decisions/0017-scrolling-blame-and-no-aws-pane.md):**
> the AWS side pane mode and the AWS menu were removed before this phase.
> The tasks below that mention "the AWS sidebar" or "the AWS pane" need a
> new home, decided at the start of the phase: a popover or menu on the
> status bar's AWS item is the likely one. The actions already defined
> (`switchProfile`, `verifyIdentity`, `ssoLogin`) are not shown anywhere yet.

**Out:** browsing AWS resources (not a goal).

> **Partly done by [ADR 0030](../decisions/0030-aws-profile-switcher-in-the-opentofu-pane.md):**
> profile names are read (`AWSProfiles`, without types) and the OpenTofu
> pane's workspace line has a profile switcher that sets the window's
> profile, persists it and marks terminals stale.

## Tasks

- [ ] INI reader for `~/.aws/config` (`[profile x]`, `[sso-session y]`,
      `[default]`) and section names only from `~/.aws/credentials`;
      respects `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE`.
      Profiles typed SSO / sso-session / assume-role / static / process,
      with region shown.
- [ ] AWS sidebar: searchable list with type icons and the active profile
      marked; detail view with identity, session expiry and actions.
- [ ] Select profile: updates the window's `ExecutionContext` (ADR 0004),
      persists in `ProjectState` (falling back to `.meridian.toml`
      `[aws] profile`), and marks terminals stale.
- [ ] Verify: `aws sts get-caller-identity --output json`, showing
      account, ARN and user ID. Errors are classified (SSO expired, invalid
      grant, no credentials, access denied, network, aws CLI missing), each
      with a fix button.
- [ ] SSO: expiry from `~/.aws/sso/cache` with the minimal Decodable
      (ADR 0004); **Log in with SSO** runs `aws sso login --profile X`
      through `TerminalStore.runInteractive`, then re-verifies.
- [ ] A line at the top of the AWS pane, `☁ profile · account · 3h12m`,
      with a warning style when expired or when env credentials were
      detected at launch (no toolbar items, ADR 0006; the pane already
      shows the credential warning).
- [ ] Notifier: 15 minutes before SSO expiry and at expiry (once each per
      session).
- [ ] Tests: INI fixtures (comments, odd spacing, sso-session
      inheritance), error classification from captured stderr samples, and
      env construction. A fake `aws` script on PATH for integration.

## Acceptance criteria

- [ ] No secret value appears in UI, logs or memory dumps of Meridian's
      own models (review the code paths).
- [ ] Switching profiles in one window doesn't affect another window or
      any shell outside Meridian.
- [ ] An expired SSO session shows clearly, and re-login is two clicks.
- [ ] Notifications work in the installed app.

## Kickoff prompt

```
We're starting Phase 09 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md
(AWS), docs/decisions/0004-scoped-context.md, docs/ARCHITECTURE.md
(§4 AWS) and docs/phases/09-aws.md. Propose a short plan, then implement.
Treat secret handling as a hard requirement and point out every place
credentials could leak. Tick boxes in the phase file, keep the build
warning-free, and give me a manual test checklist. Don't commit until I ask.
```
