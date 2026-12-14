import Foundation
import MeridianCore
import MeridianTofu
import Observation

// The per-window feature stores (ARCHITECTURE §1) that are still empty:
// `ProjectModel` already owns one of each so the window's shape is fixed, and
// each phase fills in its store (and moves it into its feature folder) without
// touching the shell. Each calls its actor service, never `Process` directly.
// `FilesStore`, `EditorStore`, `GitStore` and `TerminalStore` live in their
// feature folders.

/// The errors and warnings found in the project's files, counted in the
/// status bar as VS Code does. Nothing reports any yet: Phase 08's
/// diagnostics pipeline (YAML and JSON validation) and Phase 11's
/// `tofu validate` fill it, and the count then opens their Problems
/// popover. Until then the status bar shows zero of each.
@MainActor @Observable final class ProblemsStore {
    private(set) var errorCount = 0
    private(set) var warningCount = 0
}

/// Root modules, workspaces, state and plans (Phases 10, 11). For now it
/// only knows whether the project has OpenTofu configuration at all, which
/// decides whether the side pane's title row shows its OpenTofu tab (ADR
/// 0016).
@MainActor @Observable final class TofuStore {
    /// Whether any `*.tf` or `*.tofu` file is near the top of the project;
    /// false until the first look finishes.
    private(set) var hasConfiguration = false

    /// Looks for configuration off the main actor. Called when the window
    /// opens and when it becomes active again, since the user may have
    /// added the first `.tf` file in the meantime.
    func detect(root: URL) {
        Task {
            let found = await Task.detached(priority: .utility) {
                TofuDetection.containsConfiguration(in: root)
            }.value
            if found != hasConfiguration { hasConfiguration = found }
        }
    }
}

/// Profiles, identity and SSO expiry (Phase 09).
@MainActor @Observable final class AWSStore {}
