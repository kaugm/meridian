import Observation

// The per-window feature stores (ARCHITECTURE §1) that are still empty:
// `ProjectModel` already owns one of each so the window's shape is fixed, and
// each phase fills in its store (and moves it into its feature folder) without
// touching the shell. Each calls its actor service, never `Process` directly.
// `FilesStore` and `EditorStore` live in Files/ and Editor/.

/// Status, staging, history and branches (Phases 06, 07, 12).
@MainActor @Observable final class GitStore {}

/// Root modules, workspaces, state and plans (Phases 10, 11).
@MainActor @Observable final class TofuStore {}

/// Profiles, identity and SSO expiry (Phase 09).
@MainActor @Observable final class AWSStore {}

/// Terminal tabs in the bottom panel (Phase 05).
@MainActor @Observable final class TerminalStore {}
