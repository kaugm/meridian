# ADR 0028: OpenTofu roots, workspaces and state

**Status:** Accepted (2026-12-14). Phase 10. Builds on
[ADR 0004](0004-scoped-context.md) and the OpenTofu tab of
[ADR 0016](0016-tofu-tab-and-quiet-status-bar.md); adds a scope to the
search field of [ADR 0015](0015-pane-switcher-search-and-tofu-item.md)
and [ADR 0023](0023-file-type-search.md). Phase 09 (AWS) was skipped;
the AWS profile still comes from `.meridian.toml` or `ProjectState`.

## Context

Phase 10 fills the OpenTofu pane: which roots, workspaces and resources
exist, and a quick look at any resource, even in states with thousands of
them. ADR 0004 set one viewed workspace (`TF_WORKSPACE`) per window, but
infrastructure repos hold several root modules (`envs/prod`,
`envs/staging`, `bootstrap`), whose workspaces differ. The phase also
asked whether resource search in the title bar is a third scope or a
prefix.

## Decision

- **MeridianTofu** depends on Core (`Exec`) and Formats (the lazy JSON
  DOM). Formats is a shared base library like Core, not a feature, so the
  rule that feature libraries never import each other still holds.
- **Roots** (`TofuRootFinder`): folders whose `*.tf`/`*.tofu` declare a
  backend, a provider block or module calls, or that have `.terraform`.
  A folder another folder calls as a local module (`source = "./…"`) is
  not a root unless it has a backend or `.terraform`. Nested roots are
  listed. `.meridian.toml`'s `[tofu] roots` replaces the search. Files are
  read line by line, not parsed as HCL.
- **The viewed workspace is per root.** `ProjectState.tofuWorkspaces` maps
  a root's path to its viewed workspace, and `tofuRoot` remembers the
  root the pane shows. The window's `ExecutionContext.tofuWorkspace` is
  the shown root's; each root's commands use their own
  (`TofuStore.context(for:)`). The old window-wide `tofuWorkspace` is no
  longer read, since it named no root.
- **View vs switch.** The pane's workspace line (`◇ staging`, orange while
  viewed) has a menu: *View in This Window* sets `TF_WORKSPACE` and never
  touches `.terraform/environment`; *Switch Folder's Workspace* runs
  `tofu workspace select` after an alert saying every terminal in the
  folder follows. Listing and selecting always run without
  `TF_WORKSPACE`, which tofu reports and refuses to change.
  *New Workspace…* runs `tofu workspace new` and then selects the
  folder's previous workspace again, so creating one only adds it to the
  list; the window views it. *Delete Workspace…* needs the name typed and
  never forces: tofu refuses a workspace that tracks resources.
- **`tofu init`**: a cheap look at the files (no `.terraform`, a locked
  provider not installed, a module call not in `modules.json`), and tofu's
  own "run tofu init" errors, show a banner with *Run tofu init…*, which
  asks, then runs it in a terminal tab (`TerminalStore.runInteractive`)
  without `TF_WORKSPACE`, and looks again when it exits.
- **State**: `tofu show -json` through `Exec` with the root's context
  (cancellable, a 10-minute timeout, elapsed time shown), parsed into the
  lazy DOM and indexed by module (`TofuState`): one walk over each
  resource object's keys, values left unread. If the output can't be
  used, `tofu state list` builds the tree and `tofu state show` shows a
  resource as text. States are cached per root and workspace in memory
  until *Reload State* or the window closes.
- **State tree**: an `NSOutlineView` (ADR 0005) of modules › resources,
  module calls first, with each module's count of resources below it and
  an SF Symbol per kind of type (`TofuResourceSymbol`). Its filter takes
  words that must all match: address or type text, or `attr=value` on
  `values` (`tags.env=prod`, `ami=` for any value). While filtering it
  lists matching resources by full address with the matches highlighted.
- **Resource inspector in the editor area**, where a diff or commit shows:
  the address, root, workspace, type, provider and a link to the
  `resource`/`data` block (via `.terraform/modules/modules.json` or local
  sources), Copy Address, Copy `tofu state show` command (prefixed with
  `TF_WORKSPACE=…` while viewing, since a pasted shell is on the folder's
  workspace) and Open in Terminal. Below is the JSON inspector of Phase 08
  over the resource's object (attributes, `depends_on`, provider).
- **Sensitive values** (`sensitive_values`, `SensitiveMask`): shown as
  `‹sensitive›`, not expandable, Copy Value disabled, until revealed one
  by one (double-click or *Reveal Value*). The inspector's filter and the
  tree's `attr=value` never match a sensitive value, so a search can't
  tell what one is.
- **Resource search is a third scope, "Files | Text | State"**, offered
  only in OpenTofu projects (View › Search OpenTofu State; Tab cycles the
  scopes). A prefix would have overloaded the Files query, which already
  takes `.tf` type words, and would load states as a side effect of
  typing a filename like `aws_vpc.tf`. State searches every root's state
  in its current workspace, loading states not yet cached (shared with
  the pane's cache), and lists matches grouped by root in the tree's
  place; a click shows the resource in the inspector.
- **Status bar**: the cube shows the shown root's workspace (the folder's,
  or the viewed one in orange) and "init needed" in orange.

## Consequences

- A window can view different workspaces in different roots; the OpenTofu
  tab and status bar show the shown root's.
- `tofu workspace new` briefly selects the new workspace for the folder
  before Meridian puts the previous one back.
- Blocks written on one line (`module "x" { source = "./x" }`) aren't
  read as module calls; `[tofu] roots` covers unusual layouts.
- Revealed values stay hidden from the inspector's filter.
