# Phase 11: OpenTofu validate, fmt, plan

**Goal:** catch errors early, keep code formatted, and understand a plan at
a glance. Meridian never applies anything.

**Depends on:** 10

> Decisions are in [ADR 0029](../decisions/0029-opentofu-validate-fmt-plan.md);
> [ADR 0046](../decisions/0046-direct-fmt-and-plan-output-in-the-editor-area.md)
> later dropped the fmt preview and moved the plan's output into the editor area.
> There is no Tofu menu (ADR 0017): the actions are in the OpenTofu pane's
> context menu, and Format › Validate / Format Document reach tofu for an
> open `.tf` file. ⌥⌘V and ⌥⌘P were dropped, since a context menu can't
> fire them.

## Scope

**In:** `tofu validate -json` → diagnostics, `tofu fmt` preview and apply,
running a plan with streamed output, parsing plan JSON, the structured plan
view, save/copy hand-off, and notifications.

**Out:** apply, in any form.

## Tasks

- [x] Validate: Tofu menu and Tofu pane context menu, run on demand and optionally
      on save (setting). `-json` diagnostics feed the 08 diagnostics
      pipeline (gutter, underline, Problems), with click-to-open at the
      range.
- [x] Fmt: `tofu fmt -check -diff -recursive` shown in the inline diff
      view; "Apply formatting" (confirm) runs `tofu fmt`; open buffers
      reload. Optional format-on-save for `.tf` (setting, default off).
- [x] Plan run: a sheet with options (target root, workspace from context,
      `-refresh-only`, `-destroy` with a warning label, `-target` list,
      var files from the root). Runs `tofu plan -out=<session tmp>
      -input=false` with streamed, colored output, and Cancel (SIGINT,
      then SIGTERM).
- [x] Plan model: `tofu show -json <plan>` → `resource_changes`, grouped by
      action (create / update / replace / delete / read / no-op hidden),
      with attribute before/after, `after_unknown` ("known after apply"),
      and `replace_paths` explaining replacements. Output changes and
      drift (`resource_drift`) are separate sections.
- [x] Plan view: a summary bar (`+3 ~2 ±1 −1`, with color *and* symbol),
      a grouped list by module, and a detail pane with an attribute-level
      diff (reusing the diff styling), sensitive values masked, and
      destroy/replace visually prominent.
- [x] Hand-off: *Save Plan…* (choose a location), *Copy apply command*
      (`tofu apply <saved path>`, enabled only after saving). The plan
      temp folder is deleted on window close.
- [x] Notification when a plan finishes while in the background, with a
      count summary.
- [x] Tests: plan JSON fixtures (create/update/replace/delete, nested
      modules, unknowns, sensitive, drift); grouping and summary.
- [x] Code review: grep the codebase to confirm no `tofu apply` invocation
      exists. Add a unit test that fails if `Exec` is ever called with
      `apply` for tofu.
      *`CommandGuard` makes `Exec` refuse it; `execNeverRunsTofuApply` and
      `noSourceFileBuildsAnApplyCommand` (MeridianCoreTests) enforce it.*

## Acceptance criteria

- [ ] Validate errors land in the editor at the right places.
      *Positions checked against real tofu output (`validatesAndPlans`,
      `turnsDiagnosticsIntoEditorPositions`); awaits the check in the app.*
- [x] The fmt preview matches what `tofu fmt` then does.
      *`fmtPreviewMatchesWhatFmtWrites` applies the preview's hunks and
      compares with the files real `tofu fmt` wrote.*
- [ ] A real plan against your infra reads clearly; replacements and
      destroys can't be missed.
      *Awaits your check against real infrastructure.*
- [x] There is no apply path anywhere, enforced by a test.

## Kickoff prompt

```
We're starting Phase 11 of Meridian. Read CLAUDE.md, docs/REQUIREMENTS.md
(OpenTofu), docs/ARCHITECTURE.md (§4 Tofu) and docs/phases/11-tofu-plan.md.
Propose a short plan, then implement. Meridian must never run tofu apply,
so include the guard test. Tick boxes in the phase file, keep the build
warning-free, and give me a manual test checklist. Don't commit until I ask.
```
