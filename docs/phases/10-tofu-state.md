# Phase 10: OpenTofu workspaces and state

**Goal:** see which tofu roots, workspaces and resources exist, and inspect
any resource quickly, even in states with thousands of resources.

**Depends on:** 08 (JSON DOM and inspector), 09 (AWS context for
backends)

> **Done without Phase 09**, which was skipped: backends get the AWS
> profile from `.meridian.toml` or the saved project state, as before.
> Decisions are in [ADR 0028](../decisions/0028-opentofu-workspaces-and-state.md).

## Scope

**In:** `MeridianTofu` (detection, workspace and state models), the Tofu
sidebar (roots › workspaces › state tree), the Tofu pane's workspace line,
scoped workspace viewing vs confirmed switching, `tofu init` handling, the
state tree with search, and the resource inspector with sensitive masking.

**Out:** validate, fmt, plan (11). Never any apply.

## Tasks

- [x] Root detection: folders with `*.tf`/`*.tofu` containing
      backend/provider/module blocks; `.meridian.toml` `[tofu] roots`
      override; nested roots listed; `tofu` missing handled.
- [x] Init state: detect a missing `.terraform` or lock mismatch and offer
      `tofu init` (confirmed), run interactively in a terminal tab.
- [x] Workspaces: `tofu workspace list` / `show`. **View** sets
      `TF_WORKSPACE` in the window context (Tofu pane `◇ staging`);
      **Switch for this folder** runs `tofu workspace select` after an
      alert explaining it affects all terminals; create and delete
      workspace (typed confirm).
- [x] State load: `tofu show -json` through `Exec` with the window context,
      cancellable, with progress, parsed into the lazy DOM; index by module
      address. Fallback to `tofu state list` plus on-demand `state show`.
- [x] State tree: modules › resources (`aws_s3_bucket.logs`,
      `module.vpc.aws_subnet.private["a"]`), counts per module, type icons,
      and a search field (address, type, or `attr=value`) with
      highlighted matches.
- [x] Resource inspector: the JSON inspector component from 08 showing
      attributes, dependencies and provider. Sensitive values (from
      `sensitive_values`) are masked with per-value reveal. Copy address,
      copy `tofu state show <addr>`, and "Open in Terminal" with that
      command.
- [x] Resource search in the title bar's search field (ADR 0023 leaves
      room for it): a word shaped like a resource type or address
      (`aws_vpc`, `aws_vpc.main`, `module.net.aws_subnet`) searches the
      state of every detected root under the project folder (each root's
      current or viewed workspace, loaded on demand through `Exec`) and
      lists matching resources grouped by root, in the tree's place like
      Text results. Choosing one opens its configuration in the resource
      inspector (sensitive values masked), with a link to the `resource`
      block in the `.tf` source. Decide in an ADR whether this is a third
      scope ("Files | Text | State") or a prefix, and cache loaded states
      per root and workspace as the state tree does.
      *A third scope, "State", in OpenTofu projects (ADR 0028).*
- [x] Refresh state button and cached state per workspace (memory only,
      cleared on window close).
- [x] Tests: fixture states (nested modules, count/for_each, data sources,
      sensitive values, 5k resources) for index and search; detection
      fixtures.

## Acceptance criteria

- [x] A 5k-resource state is browsable within the budget after
      `show -json` returns.
      *Parsing, indexing and an `attr=value` search of 5k resources take
      about 0.35 s in a debug test build (`indexesFiveThousandResourcesQuickly`).*
- [ ] Viewing a workspace never changes `.terraform/environment`; switching
      does, only after confirmation.
      *By construction (View only sets `TF_WORKSPACE`; select runs only
      from the alert); awaits the manual check.*
- [ ] Sensitive values never show unless revealed individually.
      *Masking verified in the app and by tests; reveal by double-click
      awaits the manual check.*

## Kickoff prompt

```
We're starting Phase 10 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md
(OpenTofu), docs/decisions/0004-scoped-context.md, docs/ARCHITECTURE.md
(§4 Tofu) and docs/phases/10-tofu-state.md. Propose a short plan, then
implement. Generate a large fixture state for performance testing. Tick
boxes in the phase file, keep the build warning-free, and give me a manual
test checklist. Don't commit until I ask.
```
