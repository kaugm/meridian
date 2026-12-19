import AppKit
import MeridianCore
import MeridianGit
import os

/// One row of the Git pane's changes: a path in one of its sections. The same
/// file can show twice (staged and with further unstaged changes), so the
/// section is part of its identity.
struct GitChange: Identifiable, Hashable {
    enum Section: String, CaseIterable {
        case conflicts
        case staged
        case unstaged
        case untracked

        var title: String {
            switch self {
            case .conflicts: "Merge Conflicts"
            case .staged: "Staged Changes"
            case .unstaged: "Changes"
            case .untracked: "Untracked"
            }
        }
    }

    let section: Section
    let entry: GitStatus.Entry
    /// The status shown for this row: the staged change in the Staged
    /// section, the work tree's elsewhere.
    let status: GitFileStatus

    var id: String { section.rawValue + ":" + entry.path }
    /// The path from the repository's top level.
    var path: String { entry.path }
    var name: String {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return (trimmed as NSString).lastPathComponent + (path.hasSuffix("/") ? "/" : "")
    }
    /// The folder part, shown dimmed after the name.
    var folder: String {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return (trimmed as NSString).deletingLastPathComponent
    }
    var isStaged: Bool { section == .staged }
    var isUntracked: Bool { section == .untracked }
}

/// Status, staging, commits, diffs, history, branches and remotes for one
/// window (ARCHITECTURE §4, Git). It finds the repository, keeps `git
/// status` current (refreshed from FSEvents in the work tree and the git
/// folder, and after Meridian's own git calls, coalesced so no more than one
/// runs at a time), and publishes what the Git pane, the Files tree's
/// badges, the status bar and the editor's gutter show.
/// Every git call goes through `GitService` and so through `Exec` (ADR
/// 0004); fetch, pull and push stream their progress into the pane (ADR
/// 0025).
@MainActor @Observable final class GitStore {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "git")

    // MARK: Repository

    /// The repository holding the project; nil outside one, or until found.
    private(set) var repository: GitRepository?
    /// The first look for a repository is in flight.
    private(set) var isDetecting = true
    /// Whether the project is inside a repository at all.
    var isRepository: Bool { repository != nil }

    /// The checked-out branch or detached commit, read straight from
    /// `HEAD` so the status bar follows a checkout in the terminal at once.
    private(set) var head: GitHead?
    /// Counts changes to the git folder (commits, checkouts, resets), so
    /// the branch list knows to load again.
    private(set) var revision = 0

    // MARK: Status

    /// The last `git status`; nil until the first one finishes.
    private(set) var status: GitStatus?
    /// Counts status refreshes that changed something, so the diff view
    /// and gutter markers know to read again.
    private(set) var statusRevision = 0
    /// The Files tree's badges, from `status`.
    private(set) var badges = GitBadges.empty
    /// The Changes view's rows, by section.
    private(set) var changes: [GitChange.Section: [GitChange]] = [:]
    /// The tip commit, for the branch popup.
    private(set) var lastCommit: (hash: String, subject: String, date: Date)?
    /// Local and remote branches, newest first; read when the branch popup
    /// opens and after a switch.
    private(set) var branches: [GitBranch] = []

    /// The branch against its upstream, for the status bar's "↑ 2 ↓ 0".
    /// Nil when detached, before the first commit, or for a branch with no
    /// upstream in a repository with no remote (nothing to sync with).
    var sync: GitSync? {
        guard let sync = status?.branch.sync else { return nil }
        if sync == .unpublished && publishRemote == nil { return nil }
        return sync
    }
    /// Where an unpublished branch would be pushed (`origin` if present).
    private(set) var publishRemote: String?
    /// A git command the user started from the pane is running.
    private(set) var isBusy = false

    /// The last command that failed, shown at the top of the Git pane.
    var lastError: ExecError? {
        didSet { if lastError == nil { terminalRetry = nil } }
    }
    /// When the last failure was a remote command that needed credentials
    /// git couldn't ask for: that command, to run again in a terminal tab.
    private(set) var terminalRetry: [String]?

    // MARK: Pane

    /// What the Git pane shows under its branch line: its page (staged
    /// files, changes and recent commits, ADR 0040), or one of the longer
    /// lists opened from menus, which have a way back to it.
    enum PaneView: String, CaseIterable {
        case changes
        case history
        case branches

        var title: String {
            switch self {
            case .changes: "Changes"
            case .history: "History"
            case .branches: "Branches"
            }
        }
    }

    var paneView: PaneView = .changes
    /// Asks the Branches view to focus its filter (Switch Branch…); the
    /// view clears it once done.
    var wantsBranchFilterFocus = false

    // MARK: Remote

    /// A fetch, pull or push in progress, as the Git pane's progress line
    /// shows it.
    struct RemoteOperation: Equatable {
        let command: GitRemoteCommand
        /// git's last progress report, if it gave one.
        var progress: GitProgress?
        /// git's last line of output, for when there is no progress to show.
        var lastLine = ""
    }

    private(set) var remoteOperation: RemoteOperation?
    /// A fetch, pull, push or publish is running.
    var isSyncing: Bool { remoteOperation != nil }

    // MARK: History

    /// The newest commits, for the pane's Recent Commits. Kept apart from
    /// `history`, which the History view's filter narrows.
    private(set) var recentCommits: [GitCommit] = []
    /// How many `recentCommits` lists.
    private static let recentCommitLimit = 15
    /// The History view's commits, newest first, a page at a time.
    private(set) var history: [GitCommit] = []
    /// The last page came back short: there is nothing older to load.
    private(set) var historyComplete = false
    private(set) var isLoadingHistory = false
    /// The history couldn't be read (a filter git rejects, say).
    private(set) var historyError: ExecError?
    /// What the History view's filter field holds.
    var historyFilter = GitLog.Filter(.message, "")
    /// Commits to push and to pull, as of the last fetch: the History view
    /// lists them above the log.
    private(set) var outgoing: [GitCommit] = []
    private(set) var incoming: [GitCommit] = []
    /// The commit whose detail shows in the editor area, if any.
    private(set) var commitDetail: CommitDetailModel?

    // MARK: Changes view

    /// Selected rows of the Changes view, by `GitChange.id`.
    var selection: Set<String> = []
    /// The row a Shift-click extends from.
    @ObservationIgnored var selectionAnchor: String?

    // MARK: Commit box

    var commitSummary = ""
    var commitBody = ""
    /// Amend the last commit; turning it on loads that commit's message.
    private(set) var amend = false
    /// The message typed before Amend was turned on, put back when it is
    /// turned off.
    @ObservationIgnored private var draftBeforeAmend: (String, String)?
    /// The commit popup is up (`CommitPopup`).
    var isCommitPromptPresented = false

    // MARK: Diff

    /// The diff shown in the editor area, if any.
    private(set) var diff: GitDiffModel?

    // MARK: Commit search

    /// What the Power Menu's `#` found for `query`, or why it couldn't look.
    struct CommitSearch {
        let query: String
        var commits: [GitCommit] = []
        var error: String?
    }
    private(set) var commitSearch: CommitSearch?

    // MARK: Prompts

    /// The New Branch dialog is showing.
    var isCreatingBranch = false {
        didSet { if !isCreatingBranch { newBranchStart = nil } }
    }
    /// Where New Branch starts the branch: a commit or branch chosen in the
    /// History or Branches view (its ref and how to name it), or `HEAD`.
    var newBranchStart: (ref: String, label: String)?
    /// The Initialize Repository confirmation is showing.
    var isConfirmingInit = false

    // MARK: Wiring (set by ProjectModel)

    /// The window's current scope, for every git call.
    @ObservationIgnored var context: () -> ExecutionContext = { ExecutionContext() }
    /// Runs a command in a terminal tab (`TerminalStore.runInteractive`),
    /// where git can ask for credentials.
    @ObservationIgnored var runInteractive: ([String]) async -> Int32 = { _ in 1 }
    /// Posts a notification (title, body) if Meridian is in the background
    /// and the user wants them (`Notifier`).
    @ObservationIgnored var notify: (String, String) -> Void = { _, _ in }
    /// Pull rebases instead of fast-forwarding only (Settings › General).
    @ObservationIgnored var pullRebases: () -> Bool = { false }
    /// Whether the Git pane is showing: failures there show in the pane,
    /// elsewhere (the status bar's popups) in an alert.
    @ObservationIgnored var isPaneVisible: () -> Bool = { false }
    /// Shows the Git pane.
    @ObservationIgnored var showPane: () -> Void = {}
    /// Opens the Power Menu (`:` and `/` in the pane).
    @ObservationIgnored var openPowerMenu: (PaletteMode) -> Void = { _ in }
    /// Incremented when the pane's page should take the keyboard.
    var pageFocusRequest = 0
    /// Opens a file (an absolute path) in the editor.
    @ObservationIgnored var openFile: (String) -> Void = { _ in }
    /// The window, for confirmation sheets.
    @ObservationIgnored weak var window: NSWindow?
    /// The status bar's branch item, so Switch Branch… can open its popup.
    @ObservationIgnored let branchAnchor = StatusMenuAnchor()

    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var service: GitService?
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var remoteTask: Task<Void, Never>?
    @ObservationIgnored private var commitSearchTask: Task<Void, Never>?
    /// What the remote list and tip commit were last read for: the tip's
    /// hash and the git config's modification date. Most refreshes follow
    /// a work tree edit, which changes neither, so they run `git status`
    /// alone (Phase 13).
    @ObservationIgnored private var readCommit: String??
    @ObservationIgnored private var readConfigDate: Date??
    /// The filter the loaded history was read with, so a reload knows
    /// whether to keep the pages already loaded or start over.
    @ObservationIgnored private var loadedFilter: GitLog.Filter?
    /// Bumped by each history reload, so an older read that finishes late
    /// doesn't overwrite a newer one.
    @ObservationIgnored private var historyGeneration = 0

    // MARK: Lifecycle

    /// Finds the repository holding `root`, reads its status and starts
    /// watching its git folder. The work tree's changes come from the
    /// Files tree's FSEvents stream through `workTreeChanged()`.
    func start(root: URL) {
        self.root = root
        head = GitHead.gitDirectory(containing: root).flatMap(GitHead.read(gitDirectory:))
        Task { await detect() }
    }

    private func detect() async {
        guard let root else { return }
        let repository = await GitService.detect(in: root, context: context())
        isDetecting = false
        self.repository = repository
        watcher?.stop()
        watcher = nil
        guard let repository else {
            service = nil
            status = nil
            badges = .empty
            changes = [:]
            return
        }
        service = GitService(repository: repository)
        readCommit = nil
        readConfigDate = nil
        readHead()
        watcher = DirectoryWatcher(root: ProjectRef.canonicalPath(repository.gitDirectory.path)) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.revision += 1
                self.readHead()
                self.scheduleRefresh()
            }
        }
        scheduleRefresh()
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        remoteTask?.cancel()
    }

    /// Something in the work tree changed (from the Files tree's FSEvents).
    func workTreeChanged() {
        scheduleRefresh()
    }

    private func readHead() {
        let head = repository.flatMap { GitHead.read(gitDirectory: $0.gitDirectory) }
        if head != self.head { self.head = head }
    }

    // MARK: Refreshing

    /// Reads the status again. While one read runs, further requests
    /// collapse into a single read after it, so a burst of file events
    /// costs at most two `git status` calls.
    func scheduleRefresh() {
        guard service != nil else { return }
        if isRefreshing {
            refreshPending = true
            return
        }
        isRefreshing = true
        Task {
            repeat {
                refreshPending = false
                await readStatus()
            } while refreshPending
            isRefreshing = false
        }
    }

    private func readStatus() async {
        guard let service, let repository else { return }
        let context = context()
        do {
            let status = try await service.status(context: context)
            let needsRemote = status.branch.sync == .unpublished || status.branch.upstream != nil
            let configDate = Self.configDate(of: repository)
            var remote = publishRemote
            if needsRemote, readConfigDate != configDate || (publishRemote == nil && readConfigDate == nil) {
                remote = GitSync.publishRemote(fromRemoteList:
                    (try? await service.remotes(context: context))?.joined(separator: "\n") ?? "")
                readConfigDate = configDate
            } else if !needsRemote {
                remote = nil
            }
            var commit = lastCommit
            if readCommit != .some(status.branch.commit) {
                commit = status.branch.isUnborn ? nil : await service.lastCommit(context: context)
                readCommit = .some(status.branch.commit)
            }
            await apply(status, prefix: repository.prefix, remote: remote, commit: commit)
        } catch {
            // A failed background read keeps the last status; it is logged, not shown.
            Self.log.error("git status failed: \(error.summary, privacy: .public)")
        }
    }

    /// When the repository's config (where remotes live) last changed. A
    /// linked worktree's git folder names the shared one in `commondir`.
    nonisolated private static func configDate(of repository: GitRepository) -> Date? {
        var folder = repository.gitDirectory
        if let common = try? String(contentsOf: folder.appending(path: "commondir"), encoding: .utf8) {
            let path = common.trimmingCharacters(in: .whitespacesAndNewlines)
            folder = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appending(path: path).standardizedFileURL
        }
        return try? folder.appending(path: "config").resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
    }

    /// The badges and Changes rows built from a status, off the main actor:
    /// a repository with thousands of changes must not stall typing.
    private struct Derived: Sendable {
        var badges: GitBadges
        var changes: [GitChange.Section: [GitChange]]
    }

    nonisolated private static func derive(_ status: GitStatus, prefix: String) -> Derived {
        var changes: [GitChange.Section: [GitChange]] = [:]
        changes[.conflicts] = status.conflicts.map { GitChange(section: .conflicts, entry: $0, status: .conflicted) }
        changes[.staged] = status.staged.compactMap { entry in
            entry.staged.map { GitChange(section: .staged, entry: entry, status: $0) }
        }
        changes[.unstaged] = status.unstaged.compactMap { entry in
            entry.unstaged.map { GitChange(section: .unstaged, entry: entry, status: $0) }
        }
        changes[.untracked] = status.untracked.map { GitChange(section: .untracked, entry: $0, status: .untracked) }
        return Derived(badges: GitBadges(status: status, prefix: prefix), changes: changes)
    }

    private func apply(_ status: GitStatus, prefix: String, remote: String?,
                       commit: (hash: String, subject: String, date: Date)?) async {
        if remote != publishRemote { publishRemote = remote }
        if commit?.hash != lastCommit?.hash || commit?.subject != lastCommit?.subject { lastCommit = commit }
        let previous = self.status
        let derived = await Task.detached(priority: .userInitiated) { () -> Derived? in
            status == previous ? nil : Self.derive(status, prefix: prefix)
        }.value
        guard let derived, status != self.status else { return }
        self.status = status
        statusRevision += 1
        if derived.badges != self.badges { self.badges = derived.badges }
        self.changes = derived.changes
        let ids = Set(derived.changes.values.joined().map(\.id))
        if !selection.isSubset(of: ids) { selection.formIntersection(ids) }
        if let diff { Task { await diff.reload() } }
    }

    /// Every row, in the order the Changes view lists them.
    var orderedChanges: [GitChange] {
        GitChange.Section.allCases.flatMap { changes[$0] ?? [] }
    }

    var stagedCount: Int { changes[.staged]?.count ?? 0 }
    var unstagedCount: Int { (changes[.unstaged]?.count ?? 0) + (changes[.untracked]?.count ?? 0) }
    var conflictCount: Int { changes[.conflicts]?.count ?? 0 }

    // MARK: Running commands

    /// Runs a command the user asked for, shows its failure if it fails,
    /// and reads the status again either way.
    private func perform(_ work: @escaping (GitService, ExecutionContext) async throws -> Void) async -> Bool {
        guard let service else { return false }
        isBusy = true
        defer {
            isBusy = false
            scheduleRefresh()
        }
        do {
            try await work(service, context())
            lastError = nil
            return true
        } catch let error as ExecError {
            report(error)
            return false
        } catch {
            report(.launchFailed(command: ["git"], reason: error.localizedDescription))
            return false
        }
    }

    /// Shows a failure: in the pane when it is showing, else as an alert.
    /// `retry` is a command to offer in a terminal tab instead (a remote
    /// command that needed credentials).
    func report(_ error: ExecError, terminalRetry retry: [String]? = nil) {
        lastError = error
        terminalRetry = retry
        Self.log.error("git failed: \(error.summary, privacy: .public)")
        guard !isPaneVisible() else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = error.summary
        alert.informativeText = String(error.details.prefix(2000))
        if retry != nil {
            alert.informativeText += "\n\ngit couldn’t ask for credentials here. In a terminal it can."
            alert.addButton(withTitle: "Retry in Terminal")
            alert.addButton(withTitle: "Cancel")
        }
        present(alert) { [weak self] response in
            guard retry != nil, response == .alertFirstButtonReturn else { return }
            Task { await self?.retryInTerminal() }
        }
    }

    private var isUnborn: Bool { status?.branch.isUnborn ?? false }

    // MARK: Staging

    /// The rows an action on `change` applies to: the selection, when the
    /// row is part of it, else the row alone.
    func targets(for change: GitChange) -> [GitChange] {
        guard selection.contains(change.id) else { return [change] }
        return orderedChanges.filter { selection.contains($0.id) }
    }

    func stage(_ changes: [GitChange]) async {
        let paths = changes.filter { !$0.isStaged }.map(\.path)
        _ = await perform { try await $0.stage(paths, context: $1) }
    }

    func unstage(_ changes: [GitChange]) async {
        let paths = changes.filter(\.isStaged).map(\.path)
        let unborn = isUnborn
        _ = await perform { try await $0.unstage(paths, unborn: unborn, context: $1) }
    }

    /// Stages unstaged rows and unstages staged ones (Space in the list).
    func toggleStaged(_ changes: [GitChange]) async {
        if changes.allSatisfy(\.isStaged) { await unstage(changes) } else { await stage(changes) }
    }

    func stageAll() async {
        _ = await perform { try await $0.stageAll(context: $1) }
    }

    func unstageAll() async {
        let unborn = isUnborn
        _ = await perform { try await $0.unstageAll(unborn: unborn, context: $1) }
    }

    // MARK: Discarding

    /// Asks (Cancel is the default), then throws away the work tree's
    /// changes to `changes`. Untracked files go to the Trash, not `rm`.
    func confirmDiscard(_ changes: [GitChange]) {
        let changes = changes.filter { !$0.isStaged && $0.section != .conflicts }
        guard !changes.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if changes.count == 1, let change = changes.first {
            alert.messageText = change.isUntracked
                ? "Move “\(change.name)” to the Trash?"
                : "Discard changes to “\(change.name)”?"
        } else {
            alert.messageText = "Discard changes to \(changes.count) files?"
        }
        alert.informativeText = changes.contains(where: \.isUntracked)
            ? "Changed files go back to their staged or committed version. New files move to the Trash."
            : "The files go back to their staged or committed version. This can’t be undone."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: changes.allSatisfy(\.isUntracked) ? "Move to Trash" : "Discard")
        alert.buttons[1].hasDestructiveAction = true
        present(alert) { [weak self] response in
            guard response == .alertSecondButtonReturn else { return }
            Task { await self?.discard(changes) }
        }
    }

    private func discard(_ changes: [GitChange]) async {
        let tracked = changes.filter { !$0.isUntracked }.map(\.path)
        let untracked = changes.filter(\.isUntracked).map(\.path)
        _ = await perform { [repository] service, context in
            try await service.discard(tracked, context: context)
            guard let top = repository?.topLevel else { return }
            for path in untracked {
                do {
                    try FileManager.default.trashItem(at: top.appendingPathComponent(path), resultingItemURL: nil)
                } catch {
                    throw ExecError.launchFailed(command: ["trash", path], reason: error.localizedDescription)
                }
            }
        }
    }

    /// Discard All: a typed confirmation, since it touches every file.
    func confirmDiscardAll() {
        let all = (changes[.unstaged] ?? []) + (changes[.untracked] ?? [])
        guard !all.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Discard all \(all.count) changes?"
        alert.informativeText = "Changed files go back to their staged or committed version and new files move to "
            + "the Trash. Staged changes are kept. Type “discard” to confirm."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        field.placeholderString = "discard"
        alert.accessoryView = field
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard All")
        alert.buttons[1].hasDestructiveAction = true
        alert.window.initialFirstResponder = field
        present(alert) { [weak self] response in
            guard response == .alertSecondButtonReturn,
                  field.stringValue.trimmingCharacters(in: .whitespaces).lowercased() == "discard" else { return }
            Task { await self?.discard(all) }
        }
    }

    private func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    // MARK: Committing

    /// The message as git gets it: the summary, a blank line, the body.
    var commitMessage: String {
        let summary = commitSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = commitBody.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? summary : summary + "\n\n" + body
    }

    /// Commit needs a summary and something staged (or Amend, which may
    /// only reword).
    var canCommit: Bool {
        !commitSummary.trimmingCharacters(in: .whitespaces).isEmpty && (stagedCount > 0 || amend)
            && conflictCount == 0 && !isBusy
    }

    func commit() async {
        guard canCommit else { return }
        let message = commitMessage
        let amend = amend
        if await perform({ try await $0.commit(message: message, amend: amend, context: $1) }) {
            commitSummary = ""
            commitBody = ""
            self.amend = false
            draftBeforeAmend = nil
            isCommitPromptPresented = false
        }
    }

    /// Turns Amend on (loading the last commit's message) or off (putting
    /// the earlier draft back).
    func setAmend(_ on: Bool) {
        guard on != amend else { return }
        amend = on
        if on {
            draftBeforeAmend = (commitSummary, commitBody)
            guard let service else { return }
            let context = context()
            Task {
                guard let message = try? await service.lastCommitMessage(context: context), amend else { return }
                let parts = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                commitSummary = parts.first.map(String.init) ?? ""
                commitBody = parts.count > 1 ? parts[1].trimmingCharacters(in: .newlines) : ""
            }
        } else if let draft = draftBeforeAmend {
            (commitSummary, commitBody) = draft
            draftBeforeAmend = nil
        }
    }

    /// Commit… (Option-Command-C, or `c` in the pane): shows the pane, where
    /// a failure reads, and opens the commit popup. A message typed before
    /// is still there.
    func promptCommit() {
        paneView = .changes
        showPane()
        isCommitPromptPresented = true
    }

    // MARK: Diffs

    /// Shows the diff of `change` in the editor area: staged rows in Staged
    /// mode, others in Unstaged.
    func openDiff(_ change: GitChange) {
        guard let service else { return }
        let mode: GitDiff.Mode = change.isStaged ? .staged : .unstaged
        let model = GitDiffModel(source: .change(path: change.path, untracked: change.isUntracked,
                                                 unborn: isUnborn),
                                 title: change.name, mode: mode, service: service, context: context)
        diff = model
        Task { await model.reload() }
    }

    /// The editor's Compare: the buffer's unsaved text against the file
    /// that changed on disk under it.
    func compare(_ buffer: Buffer) {
        guard let text = buffer.editorView?.text else { return }
        let service = service ?? GitService(repository: GitRepository(
            topLevel: buffer.url.deletingLastPathComponent(), gitDirectory: buffer.url, prefix: ""))
        let model = GitDiffModel(source: .compare(file: buffer.url, text: text),
                                 title: buffer.name, mode: .unstaged, service: service, context: context)
        diff = model
        Task { await model.reload() }
    }

    /// Closes the diff; a commit's diff goes back to the commit's detail.
    func closeDiff() {
        diff = nil
    }

    /// Closes the diff and any commit detail (a tab was chosen).
    func closeDetail() {
        diff = nil
        commitDetail = nil
    }

    /// Opens the file behind `change` in the editor (deleted files can't be).
    func open(_ change: GitChange) {
        guard let top = repository?.topLevel, change.status != .deleted else { return }
        openFile(top.appendingPathComponent(change.path).path)
    }

    func reveal(_ change: GitChange) {
        guard let top = repository?.topLevel else { return }
        let url = top.appendingPathComponent(change.path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        }
    }

    /// The editor gutter's markers for the file at `url`: lines changed
    /// since `HEAD`. Empty outside the repository.
    func lineChanges(for url: URL) async -> [(line: Int, kind: GitLineChanges.Kind)] {
        guard let service, let repository else { return [] }
        let top = ProjectRef.canonicalPath(repository.topLevel.path)
        let file = ProjectRef.canonicalPath(url.path)
        guard file.hasPrefix(top + "/") else { return [] }
        return await service.lineChanges(String(file.dropFirst(top.count + 1)), context: context())
    }

    // MARK: Branches

    /// Reads the branch list again (the branch popup is opening).
    func loadBranches() async {
        guard let service else { return }
        if let branches = try? await service.branches(context: context()), branches != self.branches {
            self.branches = branches
        }
    }

    /// Switches to `branch`. With changes to tracked files it asks first:
    /// stash them and switch, or bring them along (git refuses if they
    /// would be overwritten, and says so). Untracked files always come along.
    func switchTo(_ branch: GitBranch) async {
        guard !branch.isCurrent else { return }
        let dirty = stagedCount + (changes[.unstaged]?.count ?? 0)
        guard dirty > 0 else { return await performSwitch(branch, stashFirst: false) }
        let name = branch.isRemote ? branch.localName : branch.name
        let alert = NSAlert()
        alert.messageText = "Switch to \(name) with local changes?"
        alert.informativeText = "\(dirty) changed \(dirty == 1 ? "file" : "files"). Stash them to get them back later "
            + "with git stash pop, or bring them to \(name). git won’t switch if they would be overwritten."
        alert.addButton(withTitle: "Stash and Switch")
        alert.addButton(withTitle: "Bring Changes")
        alert.addButton(withTitle: "Cancel")
        present(alert) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: Task { await self?.performSwitch(branch, stashFirst: true) }
            case .alertSecondButtonReturn: Task { await self?.performSwitch(branch, stashFirst: false) }
            default: break
            }
        }
    }

    private func performSwitch(_ branch: GitBranch, stashFirst: Bool) async {
        let from = head?.displayName ?? "HEAD"
        let switched = await perform { service, context in
            if stashFirst {
                try await service.stash(message: "Meridian: switching from \(from) to \(branch.name)", context: context)
            }
            try await service.switchTo(branch, context: context)
        }
        if switched { await loadBranches() }
    }

    /// Creates `name` where `newBranchStart` says (or at `HEAD`) and
    /// switches to it.
    func createBranch(_ name: String, at startPoint: String? = nil) async {
        let name = name.trimmingCharacters(in: .whitespaces)
        if await perform({ try await $0.createBranch(name, at: startPoint, context: $1) }) {
            await loadBranches()
        }
    }

    /// New Branch… starting at a commit or branch rather than `HEAD`.
    func newBranch(from ref: String, label: String) {
        isCreatingBranch = true
        newBranchStart = (ref, label)
    }

    /// Deletes a local branch after asking: an alert (Cancel the default)
    /// when its commits are merged into `HEAD` or its upstream, a typed
    /// confirmation of its name when they are not (ARCHITECTURE §3).
    func confirmDelete(_ branch: GitBranch) async {
        guard let service, !branch.isRemote, !branch.isCurrent else { return }
        let merged = await service.isMerged(branch, context: context())
        let alert = NSAlert()
        alert.alertStyle = merged ? .warning : .critical
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: merged ? "Delete" : "Delete Anyway")
        alert.buttons[1].hasDestructiveAction = true
        // Unmerged: the name must be typed (ARCHITECTURE §3, Confirmations).
        let field: NSTextField? = merged ? nil : NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        if let field {
            alert.messageText = "“\(branch.name)” has commits that aren’t merged."
            alert.informativeText = "They aren’t in \(head?.displayName ?? "HEAD")"
                + (branch.upstream.map { " or \($0)" } ?? "")
                + ". Deleting the branch leaves them unreachable. Type the branch name to delete it anyway."
            field.placeholderString = branch.name
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        } else {
            alert.messageText = "Delete the branch “\(branch.name)”?"
            alert.informativeText = "Its commits are already merged, so none are lost."
        }
        present(alert) { [weak self] response in
            guard response == .alertSecondButtonReturn else { return }
            if let field, field.stringValue.trimmingCharacters(in: .whitespaces) != branch.name { return }
            Task { await self?.deleteBranch(branch, force: !merged) }
        }
    }

    private func deleteBranch(_ branch: GitBranch, force: Bool) async {
        if await perform({ try await $0.deleteBranch(branch.name, force: force, context: $1) }) {
            await loadBranches()
        }
    }

    /// Makes `branch` track `upstream`, or nothing.
    func setUpstream(of branch: GitBranch, to upstream: String?) async {
        if await perform({ try await $0.setUpstream(of: branch.name, to: upstream, context: $1) }) {
            await loadBranches()
        }
    }

    /// Set Upstream › Other…: asks for a remote branch by name.
    func promptUpstream(for branch: GitBranch) {
        let alert = NSAlert()
        alert.messageText = "Set the upstream of “\(branch.name)”"
        alert.informativeText = "The remote branch it pulls from and pushes to, such as origin/\(branch.name)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        field.stringValue = branch.upstream ?? "\(publishRemote ?? "origin")/\(branch.name)"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Set Upstream")
        alert.addButton(withTitle: "Cancel")
        present(alert) { [weak self] response in
            let upstream = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard response == .alertFirstButtonReturn, !upstream.isEmpty else { return }
            Task { await self?.setUpstream(of: branch, to: upstream) }
        }
    }

    /// Shows the Git pane's Branches view with its filter focused: the
    /// branch menu's Switch Branch…, for when the branch isn't among the
    /// recent ones.
    func showBranches() {
        paneView = .branches
        showPane()
        wantsBranchFilterFocus = true
        Task { await loadBranches() }
    }

    /// Makes the project folder a repository, after the user confirmed.
    func initializeRepository() async {
        guard let root else { return }
        do {
            try await GitService.initialize(root, context: context())
            lastError = nil
            await detect()
        } catch {
            report(error)
        }
    }

    // MARK: Remote

    /// Pulls and pushes the branch (or publishes it), as VS Code's sync item
    /// does. The status bar's popup is where the user chooses it, so it
    /// doesn't ask again.
    func syncWithRemote() {
        guard let sync else { return }
        runRemote(GitRemoteCommand.sync(sync, remote: publishRemote ?? "origin", rebase: pullRebases()))
    }

    func fetch() { runRemote([.fetch]) }
    func pull() { runRemote([.pull(rebase: pullRebases())]) }

    /// Pushes, publishing the branch (and setting its upstream) the first time.
    func push() {
        if case .tracking = sync {
            runRemote([.push(setUpstream: nil)])
        } else {
            runRemote([.push(setUpstream: publishRemote ?? "origin")])
        }
    }

    /// Runs `commands` one after another in the background, streaming git's
    /// progress into `remoteOperation`, and stops at the first failure.
    /// When it ends, the status, branches and incoming/outgoing lists are
    /// read again, and a notification goes out if Meridian is in the
    /// background.
    private func runRemote(_ commands: [GitRemoteCommand]) {
        guard remoteTask == nil, let service, let last = commands.last else { return }
        lastError = nil
        let context = context()
        remoteTask = Task {
            var failed: (GitRemoteCommand, ExecError)?
            for command in commands {
                remoteOperation = RemoteOperation(command: command)
                do {
                    for try await line in service.remote(command, context: context) {
                        progress(line)
                    }
                } catch {
                    let error = error as? ExecError ?? .launchFailed(command: command.interactiveArguments,
                                                                     reason: error.localizedDescription)
                    failed = (command, error)
                    break
                }
            }
            remoteOperation = nil
            remoteTask = nil
            let branch = head?.displayName ?? "HEAD"
            switch failed {
            case nil:
                notify("\(last.title) finished", branch)
            case (_, .cancelled)?:
                break
            case let (command, error)?:
                let needsTerminal = GitRemoteCommand.isAuthenticationFailure(error.details)
                report(error, terminalRetry: needsTerminal ? command.interactiveArguments : nil)
                notify("\(command.title) failed", needsTerminal ? "git needs credentials: retry in a terminal."
                                                                 : error.summary)
            }
            scheduleRefresh()
            await loadBranches()
            await loadIncomingOutgoing()
        }
    }

    /// Takes one line of git's output into the progress line.
    private func progress(_ line: OutputLine) {
        guard var operation = remoteOperation else { return }
        let text = line.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if let progress = GitProgress.parse(text) {
            operation.progress = progress
        } else {
            operation.lastLine = text
        }
        if operation != remoteOperation { remoteOperation = operation }
    }

    /// Stops the running fetch, pull or push.
    func cancelRemote() {
        remoteTask?.cancel()
    }

    /// Runs the failed remote command again in a terminal tab, where git can
    /// ask for a password, token or passphrase (ADR 0004).
    func retryInTerminal() async {
        guard let command = terminalRetry else { return }
        lastError = nil
        _ = await runInteractive(command)
        scheduleRefresh()
        await loadBranches()
        await loadIncomingOutgoing()
    }

    /// Reads the commits to push and to pull. Empty without an upstream.
    func loadIncomingOutgoing() async {
        guard let service, case .tracking(_, let ahead, let behind) = sync, ahead + behind > 0 else {
            if !outgoing.isEmpty { outgoing = [] }
            if !incoming.isEmpty { incoming = [] }
            return
        }
        guard let lists = try? await service.outgoingAndIncoming(context: context()) else { return }
        if lists.outgoing != outgoing { outgoing = lists.outgoing }
        if lists.incoming != incoming { incoming = lists.incoming }
    }

    // MARK: History

    /// What the History view reloads on: the checked-out commit, how it
    /// stands against its upstream, and the filter.
    struct HistoryKey: Equatable {
        var commit: String?
        var head: String?
        var upstream: String?
        var ahead: Int?
        var behind: Int?
        var filter: GitLog.Filter
    }

    var historyKey: HistoryKey {
        let branch = status?.branch
        return HistoryKey(commit: branch?.commit, head: branch?.head, upstream: branch?.upstream,
                          ahead: branch?.ahead, behind: branch?.behind, filter: historyFilter)
    }

    /// Reads the history again. After a commit or a fetch it keeps as many
    /// commits as were loaded, so the view doesn't jump back to the first
    /// page; a new filter starts over (after a short pause while typing).
    func reloadHistory() async {
        guard let service else { return }
        let filter = historyFilter
        let filterChanged = filter != loadedFilter
        if filterChanged, loadedFilter != nil {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        guard !(status?.branch.isUnborn ?? true) else {
            history = []
            historyComplete = true
            return
        }
        historyGeneration += 1
        let generation = historyGeneration
        let limit = filterChanged ? GitLog.pageSize : min(max(history.count, GitLog.pageSize), 5 * GitLog.pageSize)
        isLoadingHistory = true
        defer { if generation == historyGeneration { isLoadingHistory = false } }
        do {
            let commits = try await service.log(limit: limit, filter: filter, context: context())
            guard generation == historyGeneration else { return }
            loadedFilter = filter
            if commits != history { history = commits }
            historyComplete = commits.count < limit
            historyError = nil
        } catch {
            guard generation == historyGeneration else { return }
            history = []
            historyError = error
        }
        await loadIncomingOutgoing()
    }

    /// Loads the next page, as the History view scrolls near its end.
    func loadMoreHistory() async {
        guard let service, !isLoadingHistory, !historyComplete, let filter = loadedFilter else { return }
        historyGeneration += 1
        let generation = historyGeneration
        isLoadingHistory = true
        defer { if generation == historyGeneration { isLoadingHistory = false } }
        guard let page = try? await service.log(skip: history.count, filter: filter, context: context()),
              generation == historyGeneration else { return }
        // Commits can arrive between pages; skip any already listed.
        let known = Set(history.suffix(GitLog.pageSize).map(\.hash))
        history += page.filter { !known.contains($0.hash) }
        historyComplete = page.count < GitLog.pageSize
    }

    /// Show File History: the History view filtered to the file at `url`.
    func showHistory(of url: URL) {
        guard let repository else { return }
        let top = ProjectRef.canonicalPath(repository.topLevel.path)
        let file = ProjectRef.canonicalPath(url.path)
        guard file.hasPrefix(top + "/") else { return }
        historyFilter = GitLog.Filter(.path, String(file.dropFirst(top.count + 1)))
        showHistory()
    }

    /// Shows the Git pane's History view.
    func showHistory() {
        paneView = .history
        showPane()
    }

    /// Reads the pane's Recent Commits again. A failed read keeps the last
    /// list; the History view shows why history can't be read.
    func loadRecentCommits() async {
        guard let service, status?.branch.isUnborn == false else {
            if !recentCommits.isEmpty { recentCommits = [] }
            return
        }
        guard let commits = try? await service.log(limit: Self.recentCommitLimit, context: context()),
              !Task.isCancelled else { return }
        if commits != recentCommits { recentCommits = commits }
    }

    /// Finds commits by message or hash, on any branch, as the Power Menu's
    /// text changes; the last results stay until the new ones are in.
    /// Empty clears them.
    func searchCommits(_ text: String) {
        commitSearchTask?.cancel()
        guard !text.isEmpty, let service else {
            commitSearch = nil
            return
        }
        commitSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            var search = CommitSearch(query: text)
            do throws(ExecError) {
                search.commits = try await service.searchCommits(text, context: context())
            } catch {
                // A repository with no commits fails too: nothing to find.
                if status?.branch.isUnborn != true { search.error = error.summary }
            }
            guard !Task.isCancelled else { return }
            commitSearch = search
        }
    }

    /// A click on a commit in the pane: opens it (its files under it in the
    /// pane, its detail in the editor area), goes back to the commit from
    /// a diff, or closes it when it is already on show.
    func toggleCommit(_ commit: GitCommit) {
        if commitDetail?.commit.hash != commit.hash {
            openCommit(commit)
        } else if diff != nil {
            diff = nil
        } else {
            commitDetail = nil
        }
    }

    /// Shows `commit`'s detail in the editor area.
    func openCommit(_ commit: GitCommit) {
        guard let service else { return }
        if commitDetail?.commit.hash == commit.hash, diff == nil { return }
        diff = nil
        let model = CommitDetailModel(commit: commit, service: service, context: context)
        commitDetail = model
        Task { await model.load() }
    }

    /// Opens the parent `hash` of the commit on show (a click in the header).
    func openCommit(hash: String) {
        if let known = (recentCommits + history + incoming + outgoing).first(where: { $0.hash.hasPrefix(hash) || hash.hasPrefix($0.hash) }) {
            openCommit(known)
        } else {
            openCommit(GitCommit(hash: hash))
        }
    }

    /// Shows the diff of one file the open commit changed; closing it goes
    /// back to the commit.
    func openDiff(_ file: GitCommitDetail.ChangedFile, in commit: GitCommit) {
        guard let service else { return }
        let title = (file.path as NSString).lastPathComponent
        let model = GitDiffModel(source: .commit(commit, file), title: title, mode: .head, service: service,
                                 context: context)
        diff = model
        Task { await model.reload() }
    }

    /// Copies a commit's full hash.
    func copyHash(_ commit: GitCommit) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(commit.hash, forType: .string)
    }
}

// MARK: - Diff model

/// What the diff view shows: one file's diff in one mode, read again when
/// the mode changes or the status does.
@MainActor @Observable final class GitDiffModel: Identifiable {
    enum Source: Equatable {
        /// A file in the Changes view, by its path from the top level.
        case change(path: String, untracked: Bool, unborn: Bool)
        /// An editor buffer's text against its file on disk.
        case compare(file: URL, text: String)
        /// A file a commit changed, against the commit's first parent.
        case commit(GitCommit, GitCommitDetail.ChangedFile)
    }

    let id = UUID()
    let source: Source
    let title: String
    var mode: GitDiff.Mode {
        didSet { if mode != oldValue { Task { await reload() } } }
    }
    private(set) var file: GitDiff.File?
    private(set) var isLoading = true
    private(set) var error: ExecError?
    /// Asks the view to move to the next (+1) or previous (-1) change.
    private(set) var stepRequest: (id: Int, direction: Int) = (0, 0)

    @ObservationIgnored private let service: GitService
    @ObservationIgnored private let context: () -> ExecutionContext

    init(source: Source, title: String, mode: GitDiff.Mode, service: GitService,
         context: @escaping () -> ExecutionContext) {
        self.source = source
        self.title = title
        self.mode = mode
        self.service = service
        self.context = context
    }

    /// The path the view names, for highlighting and the header.
    var path: String {
        switch source {
        case .change(let path, _, _): path
        case .compare(let file, _): file.path
        case .commit(_, let file): file.path
        }
    }

    /// Whether the mode picker applies: untracked files and Compare have
    /// one side only.
    var hasModes: Bool {
        if case .change(_, let untracked, _) = source { return !untracked }
        return false
    }

    func step(_ direction: Int) {
        stepRequest = (stepRequest.id + 1, direction)
    }

    func reload() async {
        let context = context()
        do {
            let diff: GitDiff
            switch source {
            case .change(let path, let untracked, let unborn):
                diff = try await service.diff(path, mode: mode, untracked: untracked, unborn: unborn, context: context)
            case .compare(let file, let text):
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent("meridian-compare-\(UUID().uuidString)")
                    .appendingPathComponent(file.lastPathComponent)
                try? FileManager.default.createDirectory(at: temporary.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: temporary)
                defer { try? FileManager.default.removeItem(at: temporary.deletingLastPathComponent()) }
                diff = try await service.diffFiles(old: file, new: temporary, context: context)
            case .commit(let commit, let file):
                diff = try await service.diff(of: file, in: commit, context: context)
            }
            let file = diff.files.first
            if file != self.file { self.file = file }
            error = nil
        } catch {
            self.error = error
        }
        isLoading = false
    }
}

// MARK: - Commit detail model

/// What the commit detail shows: the commit as the History view listed it
/// (enough for the header at once), then its full message and changed
/// files from `git show`.
@MainActor @Observable final class CommitDetailModel: Identifiable {
    let id = UUID()
    private(set) var commit: GitCommit
    private(set) var detail: GitCommitDetail?
    private(set) var error: ExecError?
    private(set) var isLoading = true

    @ObservationIgnored private let service: GitService
    @ObservationIgnored private let context: () -> ExecutionContext

    init(commit: GitCommit, service: GitService, context: @escaping () -> ExecutionContext) {
        self.commit = commit
        self.service = service
        self.context = context
    }

    func load() async {
        isLoading = true
        do {
            let detail = try await service.commitDetail(commit.hash, context: context())
            self.detail = detail
            commit = detail.commit
            error = nil
        } catch {
            self.error = error
        }
        isLoading = false
    }
}
