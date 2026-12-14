import Foundation
import MeridianCore
import Observation

// The per-window feature stores (ARCHITECTURE §1) that are still empty:
// `ProjectModel` already owns one of each so the window's shape is fixed, and
// each phase fills in its store (and moves it into its feature folder) without
// touching the shell. Each calls its actor service, never `Process` directly.
// `FilesStore`, `EditorStore`, `GitStore`, `TofuStore`, `TerminalStore`
// and `ProblemsStore` live in their own files.

/// Profiles, identity and SSO expiry (Phase 09).
@MainActor @Observable final class AWSStore {}
