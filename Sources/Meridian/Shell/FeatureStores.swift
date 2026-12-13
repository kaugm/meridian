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
/// only serves the status bar: the current branch, read from `HEAD` and
/// read again whenever the git folder changes (a checkout in the terminal,
/// say), and who last edited a file's lines (`blame`).
@MainActor @Observable final class GitStore {
    /// The checked-out branch or detached commit; nil outside a repository.
    private(set) var head: GitHead?
    /// Counts changes to the git folder (commits, checkouts, resets), so
    /// views holding a blame know to ask again.
    private(set) var revision = 0
    /// Whether the project is inside a repository at all.
    var isRepository: Bool { gitDirectory != nil }

    @ObservationIgnored private var gitDirectory: URL?
    @ObservationIgnored private var watcher: DirectoryWatcher?

    /// Finds the repository holding `root` and starts watching its git folder.
    func start(root: URL) {
        gitDirectory = GitHead.gitDirectory(containing: root)
        refresh()
        guard let gitDirectory else { return }
        watcher = DirectoryWatcher(root: ProjectRef.canonicalPath(gitDirectory.path)) { [weak self] _ in
            Task { @MainActor in
                self?.revision += 1
                self?.refresh()
            }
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

    /// Who last changed each line of the file at `url`: `git blame` through
    /// `Exec` with the window's context. Given `contents` (the bytes an
    /// unsaved buffer would save), git blames those instead of the file on
    /// disk, so line numbers match the editor. Nil outside a repository,
    /// for untracked files, or if git fails: the status bar then shows
    /// nothing rather than an error.
    func blame(_ url: URL, contents: Data?, context: ExecutionContext) async -> GitBlame? {
        guard gitDirectory != nil else { return nil }
        let arguments = GitBlame.arguments(fileName: url.lastPathComponent, fromStandardInput: contents != nil)
        let options = ExecOptions(timeout: .seconds(10), input: contents,
                                  purpose: .gitBackgroundRead, throwsOnFailure: false)
        guard let result = try? await Exec.shared.run("git", arguments, in: url.deletingLastPathComponent(),
                                                      context: context, options: options),
              result.exitCode == 0 else { return nil }
        let output = result.stdout
        // Parsing a long file's blame takes a moment; keep it off the main actor.
        return await Task.detached(priority: .utility) {
            GitBlame.parse(String(decoding: output, as: UTF8.self))
        }.value
    }
}

/// Root modules, workspaces, state and plans (Phases 10, 11).
@MainActor @Observable final class TofuStore {}

/// Profiles, identity and SSO expiry (Phase 09).
@MainActor @Observable final class AWSStore {}
