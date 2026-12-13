# ADR 0004: AWS profile and tofu workspace are scoped to Meridian's processes

**Status:** Accepted (2026-12-12)

## Decision

Every subprocess Meridian starts, whether a command or an embedded terminal
session, goes through one `Exec` layer that applies the window's
**ExecutionContext**:

- **AWS**: sets `AWS_PROFILE`, and **removes** `AWS_ACCESS_KEY_ID`,
  `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN`, which would otherwise
  silently override the profile. If Meridian itself was launched with them
  (for example from a shell through `mrd`), the AWS pane shows a warning
  and its sidebar icon an orange dot (ADR 0006).
- **Terminal sessions** get the context when they are created. Changing the
  profile afterwards marks open terminals as *stale*, with a banner offering
  **New terminal with <profile>**. Meridian never injects commands into a
  running shell.
- **Tofu**: viewing a workspace sets `TF_WORKSPACE` for Meridian's own
  commands only. "Switch workspace for this folder" (`tofu workspace
  select`, which writes `.terraform/environment` and affects every shell in
  that folder) is a separate, confirmed action.
- The selection is remembered per project in Application Support.

## Secrets

- `~/.aws/credentials`: section names only. Values are never kept.
- SSO expiry: `~/.aws/sso/cache/*.json` decoded through a struct that
  declares only `startUrl`, `region` and `expiresAt`.
- Tofu `sensitive` values are masked; revealing one is an explicit per-value
  action.
- Plan files live in a per-session 0700 temp folder and are deleted when the
  window closes, unless saved explicitly.
- Nothing secret goes into logs or notifications.
