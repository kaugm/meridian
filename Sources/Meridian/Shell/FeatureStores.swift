import Foundation
import MeridianCore
import MeridianGit
import Observation

// The per-window feature stores (ARCHITECTURE §1) that are still empty:
// `ProjectModel` already owns one of each so the window's shape is fixed, and
// each phase fills in its store (and moves it into its feature folder) without
// touching the shell. Each calls its actor service, never `Process` directly.
// `FilesStore`, `EditorStore` and `TerminalStore` live in their feature folders.

/// Status, staging, history and branches (Phases 06, 07, 12). For now it
/// only knows the current branch, for the status bar: read from `HEAD` and
/// read again whenever the git folder changes (a checkout in the terminal,
/// say).
@MainActor @Observable final class GitStore {
    /// The checked-out branch or detached commit; nil outside a repository.
    private(set) var head: GitHead?

    @ObservationIgnored private var gitDirectory: URL?
    @ObservationIgnored private var watcher: DirectoryWatcher?

    /// Finds the repository holding `root` and starts watching its git folder.
    func start(root: URL) {
        gitDirectory = GitHead.gitDirectory(containing: root)
        refresh()
        guard let gitDirectory else { return }
        watcher = DirectoryWatcher(root: ProjectRef.canonicalPath(gitDirectory.path)) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Reads `HEAD` again.
    func refresh() {
        let head = gitDirectory.flatMap(GitHead.read(gitDirectory:))
        if head != self.head { self.head = head }
    }

    func stop() {
        watcher?.stop()
        watcher = nil
    }
}

/// Root modules, workspaces, state and plans (Phases 10, 11).
@MainActor @Observable final class TofuStore {}

/// Profiles, identity and SSO expiry (Phase 09).
@MainActor @Observable final class AWSStore {}
