# Project: Ops — Terminal-Native DevOps Workspace

## 1. Product Vision

Build a lightweight, terminal-native development environment designed specifically for DevOps and Cloud Engineers.

The product is inspired by the parts of **Vim** and **VS Code** that make each enjoyable:

- From **Vim**: speed, focus, direct keyboard control, minimal resource usage, and an efficient editing experience.
- From **VS Code**: discoverability, visual navigation, mouse support, approachable controls, file previews, and an integrated workspace.

The goal is to sit between the two:

> **A lightweight, approachable engineering workspace with the efficiency of Vim and the usability of VS Code — without the complexity and overhead of a full IDE.**

It should not require users to memorize dozens of keyboard shortcuts or modal editing commands to be productive. Keyboard shortcuts should be available and efficient, but actions must also be discoverable through visible controls, menus, context menus, and mouse interactions.

This is NOT intended to be a general-purpose IDE or a VS Code clone. It is a focused workspace for infrastructure engineering.

Launch it from the terminal:

```bash
ops
ops .
ops ~/projects/infrastructure
```

## 2. Existing Environment and Constraints

I have already developed a native macOS terminal emulator with:

- Native macOS implementation.
- Terminal pane multiplexing.
- Integrated Markdown viewer and editor.
- Existing terminal rendering and input infrastructure.

**Important:** The new application does not need to implement terminal emulation, pane management, or terminal multiplexing.

It should run inside an existing terminal pane as a conventional CLI/TUI application.

The application should initially be developed as an independent executable, keeping it portable to other terminal emulators in the future.

Avoid duplicating functionality already provided by the terminal emulator.

## 3. Core UX Principles

These principles should guide every design and implementation decision.

### Easy to Discover

- Common actions should be visible on screen.
- Provide menus, action bars, context menus, and a command palette.
- Display keyboard shortcuts alongside the actions they trigger.
- Make it possible to use the application effectively without memorizing shortcuts.
- Use clear labels and sensible defaults rather than cryptic symbols alone.

### Keyboard Efficient, Not Keyboard Dependent

- Support keyboard-first workflows.
- Provide familiar shortcuts and optional Vim-style navigation.
- Do not force modal editing or require Vim expertise.
- Mouse users should be able to discover and perform all common actions.
- Keep shortcuts consistent across different views.

### Lightweight and Focused

- Fast startup and low idle resource consumption.
- Minimal visual clutter.
- No unnecessary background processes.
- No extension marketplace or general-purpose IDE features.
- Prefer focused functionality over configurability for its own sake.

### Consistent Interaction

- Use consistent navigation, selection, confirmation, and escape behavior.
- Keep important actions in predictable locations.
- Provide visible feedback after actions.
- Use confirmation dialogs for destructive or consequential operations.

## 4. Core Requirements

### A. Directory and File Navigation

Build a sophisticated file manager inspired by `ranger`, but more approachable and mouse-friendly.

Requirements:

- Navigate directories and subdirectories.
- Three-column navigation showing parent directory, current directory, and selected item preview.
- Expand and collapse directories.
- Navigate using keyboard shortcuts, including optional Vim-style `h`, `j`, `k`, and `l`.
- Full mouse support.
- Click directories and files to navigate or select.
- Scrollable directory listings and previews.
- Hidden file visibility toggle.
- File filtering.
- Fuzzy file search.
- Quick directory navigation.
- Directory bookmarks.
- Git status indicators alongside filenames.
- Context-sensitive file previews.
- Visible actions for common operations.

Support previewing:
- Markdown.
- JSON.
- YAML.
- Terraform/HCL.
- Plain text.
- Other common configuration files.

Selecting a file should allow it to be opened in an editing interface.

### B. Git Interface

Git integration is a primary feature, not an afterthought.

The application should provide a comprehensive Git interface inspired by lazygit, with discoverable controls and strong mouse support.

Requirements:

- Display current branch.
- Display working tree status.
- List modified, added, deleted, renamed, and untracked files.
- Stage and unstage individual files.
- Stage and unstage selected hunks.
- Discard changes with explicit confirmation.
- Create commits.
- View commit history.
- Switch branches.
- Create and delete branches.
- Fetch, pull, and push.
- View diffs.
- Compare working tree against HEAD.
- Compare staged and unstaged changes.
- View incoming and outgoing changes where practical.

**Diff visualization is especially important.**

The interface must clearly distinguish:

- Added lines.
- Removed lines.
- Modified lines.
- Untracked files.
- Staged changes.
- Unstaged changes.

Provide both inline and side-by-side diff viewing if practical.

Support syntax-aware diff rendering where possible.

Allow users to click files, navigate changes, select individual hunks, and interact with diffs using the mouse.

Use the existing Git executable rather than implementing Git functionality from scratch.

### C. AWS Profile Management

Provide an AWS profile selector integrated into the workspace.

Requirements:

- Read available profiles from `~/.aws/config` and `~/.aws/credentials`.
- Display available profiles.
- Select the active profile.
- Clearly display the currently selected profile.
- Run identity verification using AWS STS (`get-caller-identity`).
- Display account ID, ARN, and identity information.
- Indicate authentication failures or expired credentials.
- Support profiles using AWS SSO.
- Provide a convenient way to refresh or reauthenticate SSO sessions.

The application should not expose secret access keys or session tokens.

Profile selection should be explicit and should not silently change the user's global shell environment.

Where possible, scope profile selection to commands executed through the application.

### D. YAML and JSON Support

YAML and JSON are essential configuration formats for my daily work.

These should receive significantly more attention than generic text files.

#### YAML

- Syntax highlighting.
- Correct indentation visualization.
- YAML parsing and validation.
- Clear error messages.
- Line and column references for parsing errors.
- Folding and unfolding nested structures.
- Search within documents.
- Basic structural navigation.
- Formatting and indentation correction.
- Support Kubernetes manifests and other infrastructure YAML.

#### JSON

- Syntax highlighting.
- Formatting and pretty-printing.
- Minification.
- Validation.
- Error reporting with line and column references.
- Folding and unfolding objects and arrays.
- Structural navigation.
- Search by key and value.
- Easy inspection of deeply nested structures.

Prefer established parsing libraries rather than implementing parsers manually.

### E. OpenTofu / Terraform Support

OpenTofu is a major part of the intended workflow.

Provide a dedicated OpenTofu interface.

Requirements:

**Workspace Management**
- Detect OpenTofu projects.
- Display available workspaces.
- Show the currently selected workspace.
- Switch workspaces.
- Clearly identify the current workspace.

**State Inspection**
- Display resources in the current state.
- Group resources by module where possible.
- Display resource addresses.
- Inspect individual resource state.
- Search and filter resources.
- Display resource attributes.
- Support nested modules.
- Make it easy to inspect large state files.

Use existing OpenTofu CLI functionality, particularly:

```bash
tofu workspace list
tofu workspace show
tofu state list
tofu state show
```

Do not implement Terraform/OpenTofu state parsing from scratch unless necessary.

**Additional functionality to consider:**
- `tofu fmt` execution.
- `tofu validate` execution.
- Plan execution and output inspection.
- Clearly distinguish plan additions, changes, and deletions.
- Display the current project and workspace context.

All potentially destructive actions must require explicit user confirmation.

Never automatically apply infrastructure changes.

## 5. User Interface and Interaction

The application should feel like a polished terminal utility with the usability of a small native application.

### Design Philosophy

- Minimalist.
- Dark-first design.
- Clean typography.
- Compact but readable.
- Consistent spacing.
- High information density without visual clutter.
- Fast navigation.
- No unnecessary animations.
- No excessive borders or decorative elements.

Take inspiration from:

- `ranger` for directory navigation.
- `lazygit` for Git workflows.
- `fzf` for fuzzy searching.
- Vim for efficient keyboard navigation and editing.
- VS Code for discoverable actions, visual feedback, file navigation, and approachable interaction.

### Mouse Support

Mouse support is a major requirement.

Do not build a keyboard-only application.

Support:
- Clicking files and directories.
- Clicking navigation controls.
- Selecting files and Git changes.
- Scrolling lists and previews.
- Clicking diff hunks.
- Selecting AWS profiles.
- Selecting OpenTofu workspaces and resources.
- Context menus where appropriate.
- Visible buttons or action controls for common operations.

### Keyboard Support

Provide configurable shortcuts, but do not make memorization a prerequisite for using the application.

Suggested defaults:

| Key | Action |
|---|---|
| `j` / `k` | Navigate up/down |
| `h` / `l` | Navigate parent/child |
| `Enter` | Open/select |
| `Esc` | Back/close |
| `/` | Search |
| `:` | Open command palette |
| `Tab` | Switch panels |
| `Space` | Select/toggle |
| `?` | Show shortcuts |

These are suggestions, not rigid requirements. Avoid conflicts with normal text editing.

Provide:
- A visible command palette with searchable actions.
- Menus or action bars showing common actions.
- Contextual actions based on the selected file or panel.
- Shortcut hints beside menu items.
- A help overlay listing available shortcuts.
- Consistent shortcuts across the application.

The command palette should make less frequently used functionality discoverable without requiring the user to remember its exact command.

## 6. Architecture and Technology

Evaluate the best architecture before implementation.

Preferred direction:

- Standalone CLI/TUI executable.
- Lightweight runtime.
- Independent modules for each feature.
- Reusable shared components.
- Native terminal rendering.
- Minimal external dependencies.
- Existing system CLI tools wherever possible.

### Language Considerations

Evaluate two options:

**Swift**
- Allows reuse of existing code from my macOS terminal emulator.
- Potentially allows reuse of Markdown rendering and editing functionality.
- Keeps the ecosystem consistent.

**Go**
- Strong terminal UI ecosystem.
- Bubble Tea for application architecture.
- Bubbles for reusable components.
- Lip Gloss for styling.
- Good portability.

Do not select a language solely based on popularity. Consider the ability to reuse existing code and the quality of the resulting application.

### Suggested Components

Investigate:

- Bubble Tea.
- Bubbles.
- Lip Gloss.
- Tree-sitter.
- Existing YAML and JSON parsing libraries.
- Git CLI.
- AWS CLI.
- OpenTofu CLI.

Avoid reinventing existing tools.

### Module Organization

A possible structure:

```text
ops/
├── cmd/
│   └── ops/
├── internal/
│   ├── app/
│   ├── ui/
│   ├── navigation/
│   ├── filesystem/
│   ├── preview/
│   ├── editor/
│   ├── git/
│   ├── aws/
│   ├── yaml/
│   ├── json/
│   ├── tofu/
│   ├── search/
│   └── config/
├── assets/
└── README.md
```

This is a suggested starting point, not a mandatory structure.

## 7. Non-Goals

Do not build:

- An Electron application.
- A browser-based application.
- A VS Code clone.
- An extension marketplace.
- An AI coding assistant.
- A full debugging framework.
- A container management platform.
- A replacement for Git, AWS CLI, or OpenTofu.
- Terminal emulation or pane multiplexing.

The application should complement existing command-line tools rather than replace them.

## 8. Performance Requirements

Performance is a core product requirement.

Prioritize:

- Fast startup.
- Low idle memory consumption.
- Low CPU usage.
- Efficient rendering.
- Responsive mouse and keyboard interaction.
- Lazy loading of directory contents and previews.
- Efficient handling of large Git repositories.
- Efficient inspection of large JSON/YAML documents and Terraform states.

Avoid unnecessary background processes.

Do not initialize expensive integrations until they are needed.

## 9. Safety and Reliability

- Never expose AWS credentials.
- Never silently change global AWS configuration.
- Never automatically apply Terraform/OpenTofu plans.
- Require confirmation for destructive Git operations.
- Avoid accidental deletion or overwriting of files.
- Clearly communicate command failures.
- Handle missing external tools gracefully.
- Handle terminal resizing and interrupted sessions safely.

## 10. Development Approach

Build incrementally.

Do not attempt to implement every feature simultaneously.

Suggested milestones:

**Milestone 1: Foundation**
- CLI executable.
- Terminal rendering.
- Input handling.
- Mouse support.
- Main application layout.
- Configuration system.
- Visible navigation and action patterns.
- Command palette.

**Milestone 2: File Manager**
- Directory navigation.
- Three-column layout.
- File previews.
- Search and filtering.
- File opening.

**Milestone 3: Git**
- Repository detection.
- File status.
- Diff viewer.
- Staging and unstaging.
- Commit and branch management.

**Milestone 4: Configuration Files**
- YAML syntax and validation.
- JSON syntax and validation.
- Formatting.
- Structural navigation.

**Milestone 5: AWS**
- Profile discovery.
- Profile selection.
- STS identity verification.
- SSO support.

**Milestone 6: OpenTofu**
- Project detection.
- Workspace selection.
- State resource listing.
- Resource inspection.
- Plan visualization.

## 11. Expected Deliverables

Before implementation:

1. Evaluate Swift versus Go.
2. Propose the application architecture.
3. Identify dependencies and their trade-offs.
4. Identify opportunities to reuse code from the existing terminal emulator.
5. Present an implementation plan.

During implementation:

- Keep modules independent.
- Write maintainable code.
- Avoid unnecessary abstractions.
- Test core functionality.
- Document important architectural decisions.

The final product should be a fast, polished, terminal-native DevOps workspace that combines Vim's efficiency with VS Code's discoverability and ease of use.

**The guiding principle: Make powerful engineering workflows easy to discover and comfortable to use, without the overhead of a full IDE or the learning curve of a keyboard-only editor.** 
