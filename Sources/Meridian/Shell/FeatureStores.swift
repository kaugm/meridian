import Foundation
import MeridianCore
import MeridianGit
import MeridianTofu
import Observation

// The per-window feature stores (ARCHITECTURE §1) that are still empty:
// `ProjectModel` already owns one of each so the window's shape is fixed, and
// each phase fills in its store (and moves it into its feature folder) without
// touching the shell. Each calls its actor service, never `Process` directly.
// `FilesStore`, `EditorStore` and `TerminalStore` live in their feature folders.

/// Status, staging, history and branches (Phases 06, 07, 12). For now it
/// serves the status bar and the editor's blame line: the current branch,
/// read from `HEAD` and read again whenever the git folder changes (a
/// checkout in the terminal, say), how the branch stands against its
/// upstream (`sync`) and a click to sync it, and who last edited a file's
/// lines (`blame`).
@MainActor @Observable final class GitStore {
    /// The checked-out branch or detached commit; nil outside a repository.
    private(set) var head: GitHead?
    /// Counts changes to the git folder (commits, checkouts, resets), so
    /// views holding a blame know to ask again.
    private(set) var revision = 0
    /// Whether the project is inside a repository at all.
    var isRepository: Bool { gitDirectory != nil }
    /// The branch against its upstream, for the status bar's "↑ 2 ↓ 0".
    /// Nil when detached, before the first commit, or for a branch with no
    /// upstream in a repository with no remote (nothing to sync with).
    private(set) var sync: GitSync?
    /// Where an unpublished branch would be pushed (`origin` if present).
    private(set) var publishRemote: String?
    /// A sync is running in a terminal tab; the item shows it and ignores clicks.
    private(set) var isSyncing = false

    /// The window's current scope, for the git commands the store runs
    /// itself; set by `ProjectModel`.
    @ObservationIgnored var context: () -> ExecutionContext = { ExecutionContext() }
    /// Runs a command in a terminal tab (`TerminalStore.runInteractive`),
    /// where git can ask for credentials; set by `ProjectModel`.
    @ObservationIgnored var runInteractive: ([String]) async -> Int32 = { _ in 1 }

    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var gitDirectory: URL?
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var syncRead: Task<Void, Never>?

    /// Finds the repository holding `root` and starts watching its git folder.
    func start(root: URL) {
        self.root = root
        gitDirectory = GitHead.gitDirectory(containing: root)
        refresh()
        guard let gitDirectory else { return }
        readSync(after: .zero)
        watcher = DirectoryWatcher(root: ProjectRef.canonicalPath(gitDirectory.path)) { [weak self] _ in
            Task { @MainActor in
                self?.revision += 1
                self?.refresh()
                // A fetch, commit or push touches several files in a burst.
                self?.readSync(after: .milliseconds(300))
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
        syncRead?.cancel()
    }

    // MARK: Sync

    /// Reads the branch's upstream and ahead/behind counts again, after
    /// `delay`; a newer request replaces a waiting one.
    private func readSync(after delay: Duration) {
        syncRead?.cancel()
        syncRead = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                if Task.isCancelled { return }
            }
            await self?.readSyncNow()
        }
    }

    /// One cheap `git for-each-ref`, plus `git remote` when the branch has
    /// no live upstream (to know whether it can be published). Failures
    /// clear the item rather than showing an error: it is only a hint.
    private func readSyncNow() async {
        guard let root, case .branch(let branch) = head else { return setSync(nil, remote: nil) }
        let options = ExecOptions(timeout: .seconds(10), purpose: .gitBackgroundRead, throwsOnFailure: false)
        let context = context()
        guard let result = try? await Exec.shared.run("git", GitSync.arguments(branch: branch), in: root,
                                                      context: context, options: options),
              result.exitCode == 0,
              let status = GitSync.parse(String(decoding: result.stdout, as: UTF8.self))
        else { return Task.isCancelled ? () : setSync(nil, remote: nil) }
        var remote: String?
        if case .tracking = status {} else {
            if let remotes = try? await Exec.shared.run("git", ["remote"], in: root, context: context, options: options),
               remotes.exitCode == 0 {
                remote = GitSync.publishRemote(fromRemoteList: String(decoding: remotes.stdout, as: UTF8.self))
            }
        }
        if Task.isCancelled { return }
        // A local-only repository has nowhere to sync to.
        setSync(remote == nil && status == .unpublished ? nil : status, remote: remote)
    }

    private func setSync(_ sync: GitSync?, remote: String?) {
        if sync != self.sync { self.sync = sync }
        if remote != publishRemote { publishRemote = remote }
    }

    /// Pulls and pushes the branch (or publishes it) in a terminal tab, as
    /// VS Code's sync item does, then reads the counts again. The status
    /// bar asks first, since this talks to the remote.
    func syncWithRemote() async {
        guard let sync, !isSyncing else { return }
        isSyncing = true
        _ = await runInteractive(sync.syncCommand(remote: publishRemote ?? "origin"))
        isSyncing = false
        readSync(after: .zero)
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
