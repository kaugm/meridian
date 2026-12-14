# Phase 10: OpenTofu workspaces and state

**Goal:** see which tofu roots, workspaces and resources exist, and inspect
any resource quickly, even in states with thousands of resources.

**Depends on:** 08 (JSON DOM and inspector), 09 (AWS context for
backends)

## Scope

**In:** `MeridianTofu` (detection, workspace and state models), the Tofu
sidebar (roots › workspaces › state tree), the Tofu pane's workspace line,
scoped workspace viewing vs confirmed switching, `tofu init` handling, the
state tree with search, and the resource inspector with sensitive masking.

**Out:** validate, fmt, plan (11). Never any apply.

## Tasks

- [ ] Root detection: folders with `*.tf`/`*.tofu` containing
      backend/provider/module blocks; `.meridian.toml` `[tofu] roots`
      override; nested roots listed; `tofu` missing handled.
- [ ] Init state: detect a missing `.terraform` or lock mismatch and offer
      `tofu init` (confirmed), run interactively in a terminal tab.
- [ ] Workspaces: `tofu workspace list` / `show`. **View** sets
      `TF_WORKSPACE` in the window context (Tofu pane `◇ staging`);
      **Switch for this folder** runs `tofu workspace select` after an
      alert explaining it affects all terminals; create and delete
      workspace (typed confirm).
- [ ] State load: `tofu show -json` through `Exec` with the window context,
      cancellable, with progress, parsed into the lazy DOM; index by module
      address. Fallback to `tofu state list` plus on-demand `state show`.
- [ ] State tree: modules › resources (`aws_s3_bucket.logs`,
      `module.vpc.aws_subnet.private["a"]`), counts per module, type icons,
      and a search field (address, type, or `attr=value`) with
      highlighted matches.
- [ ] Resource inspector: the JSON inspector component from 08 showing
      attributes, dependencies and provider. Sensitive values (from
      `sensitive_values`) are masked with per-value reveal. Copy address,
      copy `tofu state show <addr>`, and "Open in Terminal" with that
      command.
- [ ] Resource search in the title bar's search field (ADR 0023 leaves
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
- [ ] Refresh state button and cached state per workspace (memory only,
      cleared on window close).
- [ ] Tests: fixture states (nested modules, count/for_each, data sources,
      sensitive values, 5k resources) for index and search; detection
      fixtures.

## Acceptance criteria

- [ ] A 5k-resource state is browsable within the budget after
      `show -json` returns.
- [ ] Viewing a workspace never changes `.terraform/environment`; switching
      does, only after confirmation.
- [ ] Sensitive values never show unless revealed individually.

## Kickoff prompt

```
We're starting Phase 10 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md
(OpenTofu), docs/decisions/0004-scoped-context.md, docs/ARCHITECTURE.md
(§4 Tofu) and docs/phases/10-tofu-state.md. Propose a short plan, then
implement. Generate a large fixture state for performance testing. Tick
boxes in the phase file, keep the build warning-free, and give me a manual
test checklist. Don't commit until I ask.
```
