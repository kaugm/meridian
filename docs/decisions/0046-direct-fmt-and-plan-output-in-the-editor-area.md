# ADR 0046: Format runs directly, and plan output streams into the editor area

**Status:** Accepted (2026-12-19). Replaces the fmt preview and the output
half of the Plan popup of [ADR 0029](0029-opentofu-validate-fmt-plan.md).

## Context

The user wanted Format to behave as Validate does (run, then a check mark
in the pane) instead of opening a diff to review and confirm, and found
tofu's output in the Plan popup poor to look at. The finished plan already
opens in the editor area, where it can be read and then closed.

## Decision

- **Format** (*Format <root>*, or `fmt` in the Power Menu's `%`) runs
  `tofu fmt -recursive` at once, with no preview and no alert. The pane's
  checks line shows *Formatting…*, then *✓ Formatted*; its tooltip says
  when and how many files were rewritten. tofu formats what is on disk, so
  unsaved `.tf`, `.tofu` and `.tfvars` buffers under the root are saved
  first, as Format › Validate does, and the open buffers of rewritten
  files are reloaded. A failure shows in the pane. The fmt preview, its
  diff parser and *Apply Formatting…* are gone.
- **The Plan popup** holds only the options. *Plan* closes it and opens
  the plan view in the editor area, which shows tofu's output while the
  plan runs, under the same header as a finished plan and with a status
  bar where the summary bar goes. Long lines wrap. When the plan is ready its
  changes take the output's place; a button switches between the two. A
  failed or cancelled plan keeps its output, with *Retry*.
- **Closing the view** while the plan runs leaves it running (*Run in
  Background* is gone); the pane's line shows it and opens it again, and a
  finished plan opens its changes as before. *Cancel Plan* stops it.
- The options being edited are a **draft** (`TofuStore.planDraft`) that
  becomes `planSession` when it runs, so opening *Plan…* and cancelling
  keeps the last plan.

## Consequences

Formatting changes files without asking. Git's diff is the review, and
Format Document (⇧⌘I) is still an undoable edit of one file.
