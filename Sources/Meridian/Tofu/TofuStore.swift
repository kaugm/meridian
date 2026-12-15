import AppKit
import MeridianCore
import MeridianFormats
import MeridianTofu
import Observation
import os

/// The window's OpenTofu feature (Phases 10 and 11, ADR 0028, ADR 0029):
/// root modules, their workspaces, their states, the resource shown in the
/// editor area, and validate, fmt and plan (`TofuStore+Checks`,
/// `TofuPlanSession`).
///
/// Each root has the folder's *selected* workspace (`.terraform/environment`,
/// shared with every shell there) and, optionally, a workspace the window
/// *views* through `TF_WORKSPACE` for its own commands only (ADR 0004).
/// States load on first use through `TofuService` and stay cached per root
/// and workspace in memory until Reload State or the window closes. Nothing
/// here ever applies: workspace selection, creation, deletion, `tofu init`
/// and `tofu fmt` each ask first, and a plan's hand-off is a command the
/// user copies.
@MainActor @Observable final class TofuStore {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "tofu")

    // MARK: Roots

    /// Whether the project has OpenTofu configuration at all, which decides
    /// whether the pane's title row has an OpenTofu tab (ADR 0016).
    private(set) var hasConfiguration = false
    /// Whether `tofu init` has run in any root: it left a `.terraform`
    /// folder or a `.terraform.lock.hcl` beside the configuration. The
    /// window shows its OpenTofu tab only then, so a folder with stray
    /// `.tf` files doesn't grow a pane it can't use yet.
    private(set) var isInitialized = false
    /// Root modules, by path; `.meridian.toml`'s `[tofu] roots` replaces the search.
    private(set) var roots: [TofuRoot] = []
    /// The first search for roots has finished.
    private(set) var hasFoundRoots = false
    /// The root the pane shows, by relative path.
    private(set) var selectedRootPath: String?

    var selectedRoot: TofuRoot? {
        roots.first { $0.path == selectedRootPath } ?? roots.first
    }

    // MARK: Workspaces

    /// What the pane knows about a root besides its state.
    struct RootStatus {
        var initStatus: TofuInitStatus = .ready
        /// The folder's selected workspace, from `.terraform/environment`
        /// until `tofu workspace list` says otherwise.
        var folderWorkspace = TofuWorkspaces.defaultName
        /// From `tofu workspace list`, once it ran.
        var workspaces: TofuWorkspaces?
        var workspaceError: ExecError?
    }

    private(set) var statuses: [String: RootStatus] = [:]
    /// Workspaces viewed through `TF_WORKSPACE`, by root path (saved).
    private(set) var viewed: [String: String] = [:]
    /// A workspace command or `tofu init` is running.
    private(set) var isBusy = false
    /// The last workspace command's failure, shown in the pane.
    var lastError: ExecError?

    func status(of root: TofuRoot) -> RootStatus { statuses[root.path] ?? RootStatus() }

    /// The workspace the window's commands use in `root`: the viewed one,
    /// or the folder's.
    func workspace(of root: TofuRoot) -> String {
        viewed[root.path] ?? status(of: root).folderWorkspace
    }

    /// The selected root's viewed workspace: the window's `TF_WORKSPACE`.
    var viewedWorkspace: String? {
        selectedRoot.flatMap { viewed[$0.path] }
    }

    // MARK: States

    struct StateKey: Hashable {
        let root: String
        let workspace: String
    }

    enum StateLoad {
        case loading(since: Date)
        case loaded(TofuState, at: Date)
        case failed(ExecError)
        /// tofu asked for `tofu init`.
        case needsInit(String)
    }

    /// Loaded and loading states, per root and workspace; memory only.
    private(set) var states: [StateKey: StateLoad] = [:]

    func key(for root: TofuRoot) -> StateKey {
        StateKey(root: root.path, workspace: workspace(of: root))
    }

    /// The selected root's state in its current workspace.
    var currentLoad: StateLoad? {
        selectedRoot.flatMap { states[key(for: $0)] }
    }

    /// The shown state is being read.
    var isLoadingCurrent: Bool {
        if case .loading = currentLoad { true } else { false }
    }

    var currentState: TofuState? {
        if case .loaded(let state, _) = currentLoad { state } else { nil }
    }

    // MARK: Tree filter

    /// The state tree's search: address, type or `attr=value` (TofuStateQuery).
    var filter = "" {
        didSet { if filter != oldValue { scheduleFilter() } }
    }
    /// Matches in the current state, nil while there is no filter.
    private(set) var filterMatches: [TofuStateMatch]?
    private(set) var isFiltering = false
    /// Bumped whenever the tree's rows change (new state, new filter).
    private(set) var treeRevision = 0

    // MARK: Detail

    /// The resource shown in the editor area, if any.
    private(set) var detail: TofuResourceDetail?

    // MARK: Validate, fmt and plan (Phase 11)

    /// Roots whose `tofu validate` is running.
    var validating: Set<String> = []
    /// Each root's last validation, for the pane's line.
    var validations: [String: TofuValidationSummary] = [:]
    /// The fmt preview shown in the editor area.
    var fmtPreview: TofuFmtPreview?
    /// The latest plan: configured in, running in and shown by the sheet,
    /// then shown in the editor area. One at a time per window.
    var planSession: TofuPlanSession?
    /// The Plan sheet is up.
    var isPlanSheetPresented = false
    /// The plan view fills the editor area.
    var showsPlan = false

    // MARK: Search (the title bar's State scope)

    /// The State scope's results: matches per root, in root order.
    private(set) var search: TofuStateSearchResult?

    // MARK: Wiring (set by ProjectModel)

    /// The window's scope (AWS profile); each root adds its viewed workspace.
    @ObservationIgnored var baseContext: () -> ExecutionContext = { ExecutionContext() }
    /// Runs a command in a new terminal tab with the given context and folder.
    @ObservationIgnored var runInteractive: ([String], ExecutionContext, String) async -> Int32 = { _, _, _ in 1 }
    /// Saves the viewed workspaces and the selected root in `ProjectState`.
    @ObservationIgnored var persist: ([String: String], String?) -> Void = { _, _ in }
    /// Opens a file at a line in the editor.
    @ObservationIgnored var openSource: (URL, Int) -> Void = { _, _ in }
    /// A resource is about to show in the editor area: closes a diff there.
    @ObservationIgnored var showsDetail: () -> Void = {}
    /// `.meridian.toml`'s `[tofu] roots`.
    @ObservationIgnored var configuredRoots: () -> [String] = { [] }
    @ObservationIgnored weak var window: NSWindow?
    /// A validation finished: its diagnostics by file, for the Problems
    /// store and open buffers.
    @ObservationIgnored var validated: (TofuRoot, [URL: [Diagnostic]]) -> Void = { _, _ in }
    /// Opens the Problems popup (after a validate the user asked for).
    @ObservationIgnored var showProblems: () -> Void = {}
    /// Open buffers of these files with unsaved changes; `saveFiles` saves
    /// them and says whether all saved.
    @ObservationIgnored var unsavedFiles: ([URL]) -> [String] = { _ in [] }
    @ObservationIgnored var saveFiles: ([URL]) -> Bool = { _ in true }
    /// Reads these files' open buffers again from disk (after `tofu fmt`).
    @ObservationIgnored var reloadFiles: ([URL]) -> Void = { _ in }
    /// Shows the OpenTofu pane, where failures read.
    @ObservationIgnored var showPane: () -> Void = {}
    /// Posts a notification when the app is in the background.
    @ObservationIgnored var notify: (String, String) -> Void = { _, _ in }

    @ObservationIgnored let service = TofuService()
    /// Where this window's plan files go; made on first use, readable only
    /// by the user (plans hold sensitive values), deleted on close.
    @ObservationIgnored private var planFolderURL: URL?
    @ObservationIgnored private var planCount = 0
    @ObservationIgnored private var project: URL?
    @ObservationIgnored private var loadTasks: [StateKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var detectTask: Task<Void, Never>?
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var pendingChanges: Set<String>??

    /// Restores the saved selections before the first detection.
    func restore(viewed: [String: String], root: String?) {
        self.viewed = viewed
        selectedRootPath = root
    }

    /// Stops running loads, searches and plans, and deletes the plan files
    /// (the window is closing).
    func stop() {
        planSession?.cancel()
        if let planFolderURL { try? FileManager.default.removeItem(at: planFolderURL) }
        planFolderURL = nil
        loadTasks.values.forEach { $0.cancel() }
        loadTasks = [:]
        filterTask?.cancel()
        searchTask?.cancel()
        detectTask?.cancel()
        changeTask?.cancel()
    }

    // MARK: Detection

    /// The work tree changed in `folders` (nil: anywhere). Looks for roots
    /// again, a second after the last change, only when a change can
    /// matter: a folder holding OpenTofu files, a known root, a folder a
    /// root went missing from, or anything under `.terraform` (workspace and init state).
    /// Edits elsewhere (a README, a YAML file) walk nothing (Phase 13).
    func filesChanged(in folders: Set<String>?) {
        guard let project else { return }
        // Folders from every batch since the last check; nil once any
        // batch said "anywhere".
        if let pending = pendingChanges {
            pendingChanges = .some(pending.flatMap { old in folders.map { old.union($0) } })
        } else {
            pendingChanges = .some(folders)
        }
        changeTask?.cancel()
        changeTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let pending = pendingChanges else { return }
            pendingChanges = nil
            if let folders = pending {
                let known = roots.map(\.path)
                let relevant = await Task.detached(priority: .utility) {
                    folders.contains { TofuDetection.mayAffectRoots($0, project: project, knownRoots: known) }
                }.value
                guard relevant else { return }
            }
            detect(root: project)
        }
    }

    /// Finds roots and reads each one's selected workspace and whether it
    /// needs `tofu init`, all from files (no tofu runs). Called when the
    /// window opens, and from `filesChanged` when roots or `.terraform`
    /// change, in Meridian or outside it.
    func detect(root project: URL) {
        self.project = project
        let overrides = configuredRoots()
        detectTask?.cancel()
        detectTask = Task {
            let found = await Task.detached(priority: .utility) { () -> (Bool, Bool, [TofuRoot], [String: RootStatus]) in
                let roots = TofuRootFinder.find(in: project, overrides: overrides)
                var statuses: [String: RootStatus] = [:]
                for root in roots {
                    var status = RootStatus()
                    status.folderWorkspace = TofuWorkspaces.selected(in: root.url)
                    status.initStatus = TofuInitStatus.check(root.url)
                    statuses[root.path] = status
                }
                let any = !roots.isEmpty || TofuDetection.containsConfiguration(in: project)
                let initialized = ([project] + roots.map(\.url)).contains { folder in
                    let manager = FileManager.default
                    return manager.fileExists(atPath: folder.appending(path: ".terraform").path)
                        || manager.fileExists(atPath: folder.appending(path: ".terraform.lock.hcl").path)
                }
                return (any, initialized, roots, statuses)
            }.value
            guard !Task.isCancelled else { return }
            let (any, initialized, roots, fileStatuses) = found
            if any != hasConfiguration { hasConfiguration = any }
            if initialized != isInitialized { isInitialized = initialized }
            if roots != self.roots { self.roots = roots }
            for (path, fileStatus) in fileStatuses {
                var status = statuses[path] ?? RootStatus()
                status.folderWorkspace = fileStatus.folderWorkspace
                // A failure tofu reported stays until init runs or the files say ready.
                if fileStatus.initStatus != .ready || status.initStatus == .ready {
                    status.initStatus = fileStatus.initStatus
                }
                if status.workspaces != nil, status.workspaces?.selected != fileStatus.folderWorkspace {
                    status.workspaces?.selected = fileStatus.folderWorkspace
                }
                statuses[path] = status
            }
            if let path = selectedRootPath, !roots.contains(where: { $0.path == path }) {
                selectedRootPath = nil
            }
            hasFoundRoots = true
            treeRevision += 1
        }
    }

    // MARK: AWS profile

    /// The window's AWS profile changed: the states and workspace lists
    /// read with the old credentials may belong to another account, or have
    /// failed for want of access, so they are dropped and the shown root
    /// reads them again with the new profile.
    func profileChanged() {
        loadTasks.values.forEach { $0.cancel() }
        loadTasks = [:]
        states = [:]
        for path in statuses.keys {
            statuses[path]?.workspaces = nil
            statuses[path]?.workspaceError = nil
        }
        lastError = nil
        rootOrWorkspaceChanged()
        Task { await activate() }
    }

    // MARK: Pane

    /// The pane is showing: list the selected root's workspaces and load
    /// its state, unless that already happened (laziness, ARCHITECTURE §1).
    func activate() async {
        if !hasFoundRoots, let project {
            detect(root: project)
            await detectTask?.value
        }
        guard let root = selectedRoot else { return }
        if status(of: root).workspaces == nil { await loadWorkspaces(root) }
        if states[key(for: root)] == nil, status(of: root).initStatus == .ready {
            loadState(root)
        }
    }

    /// Shows another root in the pane.
    func select(_ root: TofuRoot) {
        guard root.path != selectedRoot?.path else { return }
        selectedRootPath = root.path
        save()
        rootOrWorkspaceChanged()
        Task { await activate() }
    }

    private func save() {
        persist(viewed, selectedRootPath)
    }

    private func rootOrWorkspaceChanged() {
        treeRevision += 1
        scheduleFilter()
    }

    /// The context for `root`'s state: the window's, with its viewed
    /// workspace as `TF_WORKSPACE`.
    func context(for root: TofuRoot) -> ExecutionContext {
        let base = baseContext()
        return ExecutionContext(awsProfile: base.awsProfile, tofuWorkspace: viewed[root.path])
    }

    // MARK: Workspaces

    /// `tofu workspace list` for `root`.
    func loadWorkspaces(_ root: TofuRoot) async {
        do {
            let list = try await service.workspaces(in: root.url, context: context(for: root))
            update(root) {
                $0.workspaces = list
                $0.folderWorkspace = list.selected
                $0.workspaceError = nil
            }
            // A viewed workspace that no longer exists isn't viewed any more.
            if let view = viewed[root.path], !list.names.contains(view) {
                viewed[root.path] = nil
                save()
                rootOrWorkspaceChanged()
            }
        } catch {
            if let needed = TofuInitStatus.fromFailure(error.details) {
                update(root) { $0.initStatus = needed }
            } else if case .cancelled = error {
                return
            } else {
                update(root) { $0.workspaceError = error }
            }
        }
    }

    func update(_ root: TofuRoot, _ change: (inout RootStatus) -> Void) {
        var status = statuses[root.path] ?? RootStatus()
        change(&status)
        statuses[root.path] = status
    }

    /// Views `name` in this window only (`TF_WORKSPACE`); the folder's own
    /// workspace stops the viewing. Never touches `.terraform/environment`.
    func view(_ name: String, in root: TofuRoot) {
        let value = name == status(of: root).folderWorkspace ? nil : name
        guard viewed[root.path] != value else { return }
        viewed[root.path] = value
        save()
        rootOrWorkspaceChanged()
        if states[key(for: root)] == nil, status(of: root).initStatus == .ready { loadState(root) }
    }

    /// Switch for This Folder: `tofu workspace select`, after an alert,
    /// since it changes the workspace for every shell in the folder.
    func confirmSwitch(to name: String, in root: TofuRoot) {
        let alert = NSAlert()
        alert.messageText = "Switch \(root.displayName) to the “\(name)” workspace?"
        alert.informativeText = "This runs tofu workspace select, which writes .terraform/environment. "
            + "Every terminal and tool working in \(root.displayName) uses “\(name)” from now on, including shells "
            + "already open there. To look at “\(name)” in this window only, choose View instead."
        alert.addButton(withTitle: "Switch Workspace")
        alert.addButton(withTitle: "Cancel")
        present(alert) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await self?.switchFolder(to: name, in: root) }
        }
    }

    private func switchFolder(to name: String, in root: TofuRoot) async {
        guard await perform({ try await $0.selectWorkspace(name, in: root.url, context: $1) }, root) else { return }
        update(root) { $0.folderWorkspace = name }
        // The folder now uses it, so there is nothing left to view.
        if viewed[root.path] != nil {
            viewed[root.path] = nil
            save()
        }
        rootOrWorkspaceChanged()
        await loadWorkspaces(root)
        if states[key(for: root)] == nil { loadState(root) }
    }

    /// New Workspace…: asks for a name, creates it (the folder keeps its
    /// selection) and views it.
    func promptNewWorkspace(in root: TofuRoot) {
        let alert = NSAlert()
        alert.messageText = "New Workspace in \(root.displayName)"
        alert.informativeText = "Creates an empty workspace with tofu workspace new and views it in this window. "
            + "The folder stays on “\(status(of: root).folderWorkspace)”."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        field.placeholderString = "Workspace name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        present(alert) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            let list = self.status(of: root).workspaces ?? TofuWorkspaces(names: [], selected: "")
            if name.isEmpty { return }
            if let problem = list.problem(withNewName: name) {
                self.lastError = .failed(ExecResult(command: ["tofu", "workspace", "new", name], exitCode: 1,
                                                    stdout: Data(), stderr: problem, duration: .zero))
                return
            }
            Task {
                guard await self.perform({ try await $0.createWorkspace(name, in: root.url, context: $1) }, root) else { return }
                await self.loadWorkspaces(root)
                self.view(name, in: root)
            }
        }
    }

    /// Delete Workspace…: the name must be typed. tofu itself refuses a
    /// workspace that still tracks resources (Meridian never forces).
    func confirmDelete(_ name: String, in root: TofuRoot) {
        guard name != TofuWorkspaces.defaultName, name != status(of: root).folderWorkspace else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Delete the “\(name)” workspace of \(root.displayName)?"
        alert.informativeText = "This runs tofu workspace delete. tofu refuses if the workspace still tracks "
            + "resources. Type the workspace name to delete it."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        field.placeholderString = name
        alert.accessoryView = field
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Workspace")
        alert.buttons[1].hasDestructiveAction = true
        alert.window.initialFirstResponder = field
        present(alert) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn,
                  field.stringValue.trimmingCharacters(in: .whitespaces) == name else { return }
            Task {
                guard await self.perform({ try await $0.deleteWorkspace(name, in: root.url, context: $1) }, root) else { return }
                if self.viewed[root.path] == name {
                    self.viewed[root.path] = nil
                    self.save()
                    self.rootOrWorkspaceChanged()
                }
                self.states[StateKey(root: root.path, workspace: name)] = nil
                await self.loadWorkspaces(root)
            }
        }
    }

    /// Runs a workspace command, showing its failure in the pane.
    private func perform(_ work: (TofuService, ExecutionContext) async throws -> Void,
                         _ root: TofuRoot) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            try await work(service, context(for: root))
            lastError = nil
            return true
        } catch let error as ExecError {
            if case .cancelled = error { return false }
            lastError = error
            return false
        } catch {
            return false
        }
    }

    func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    // MARK: Plan files

    /// A new, unused plan file path in this window's plan folder.
    func newPlanFile() throws -> URL {
        let folder: URL
        if let planFolderURL {
            folder = planFolderURL
        } else {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("meridian-plans-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            planFolderURL = folder
        }
        planCount += 1
        return folder.appendingPathComponent("plan-\(planCount).tfplan")
    }

    /// The deepest root that contains `url`, for commands about a file.
    func root(containing url: URL) -> TofuRoot? {
        let path = url.standardizedFileURL.path
        return roots.filter { path.hasPrefix($0.url.standardizedFileURL.path + "/") }
            .max { $0.url.path.count < $1.url.path.count }
    }

    // MARK: Init

    /// Run tofu init…: asks, then runs it in a terminal tab where its
    /// prompts can be answered, and looks again when it ends.
    func confirmInit(_ root: TofuRoot) {
        let alert = NSAlert()
        alert.messageText = "Run tofu init in \(root.displayName)?"
        alert.informativeText = "It installs the providers and modules the configuration needs and sets up its "
            + "backend. It runs in a terminal tab, so you can answer any question it asks."
        alert.addButton(withTitle: "Run tofu init")
        alert.addButton(withTitle: "Cancel")
        present(alert) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await self?.runInit(root) }
        }
    }

    private func runInit(_ root: TofuRoot) async {
        let context = TofuService.folderContext(baseContext())
        let status = await runInteractive(["tofu", "init"], context, root.url.path)
        guard status == 0 else { return }
        update(root) {
            $0.initStatus = TofuInitStatus.check(root.url)
            $0.folderWorkspace = TofuWorkspaces.selected(in: root.url)
        }
        // Whatever failed before init may work now.
        for key in states.keys where key.root == root.path {
            if case .loaded = states[key] { continue }
            states[key] = nil
        }
        await loadWorkspaces(root)
        if root.path == selectedRoot?.path { loadState(root) }
    }

    // MARK: State

    /// Loads `root`'s state in its current workspace; with `force`, again
    /// even if it is cached (Reload State).
    func loadState(_ root: TofuRoot, force: Bool = false) {
        let key = key(for: root)
        if !force, let load = states[key] {
            if case .loaded = load { return }
            if case .loading = load { return }
        }
        loadTasks[key]?.cancel()
        states[key] = .loading(since: .now)
        let context = context(for: root)
        loadTasks[key] = Task { [service] in
            let load: StateLoad
            do throws(ExecError) {
                let state = try await service.loadState(in: root.url, context: context)
                load = .loaded(state, at: .now)
                Self.log.debug("state of \(root.path, privacy: .public) has \(state.resources.count) resources")
            } catch {
                if case .cancelled = error { return }
                if let needed = TofuInitStatus.fromFailure(error.details) {
                    self.update(root) { $0.initStatus = needed }
                    load = .needsInit(needed.reason ?? "")
                } else {
                    load = .failed(error)
                }
            }
            guard !Task.isCancelled else { return }
            self.states[key] = load
            self.loadTasks[key] = nil
            if key == self.selectedRoot.map(self.key(for:)) {
                self.treeRevision += 1
                self.scheduleFilter()
                self.detail?.stateReloaded(self.currentState)
            }
            if self.search != nil { self.runSearch(self.search?.query ?? "") }
        }
    }

    /// Stops a state load; the pane offers to try again.
    func cancelLoad(_ root: TofuRoot) {
        let key = key(for: root)
        loadTasks[key]?.cancel()
        loadTasks[key] = nil
        states[key] = .failed(.cancelled)
    }

    /// Waits for `root`'s state to be loaded (starting it if needed).
    private func loadedState(_ root: TofuRoot) async -> StateLoad? {
        let key = key(for: root)
        if states[key] == nil { loadState(root) }
        await loadTasks[key]?.value
        return states[key]
    }

    // MARK: Filter

    private func scheduleFilter() {
        filterTask?.cancel()
        let query = TofuStateQuery(filter)
        guard !query.isEmpty, let state = currentState else {
            if filterMatches != nil { filterMatches = nil; treeRevision += 1 }
            isFiltering = false
            return
        }
        isFiltering = true
        filterTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) {
                TofuStateSearch.matches(in: state, query: query) { Task.isCancelled }
            }
            let matches = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            filterMatches = matches
            isFiltering = false
            treeRevision += 1
        }
    }

    // MARK: Resource detail

    /// Shows `resource` of `root`'s current state in the editor area.
    func showResource(_ resource: TofuStateResource, in root: TofuRoot) {
        guard case .loaded(let state, _) = states[key(for: root)] else { return }
        showsDetail()
        fmtPreview = nil
        showsPlan = false
        detail = TofuResourceDetail(resource: resource, root: root, workspace: workspace(of: root),
                                    state: state, store: self)
    }

    func closeDetail() {
        detail = nil
    }

    /// Text for `tofu state show` of a resource from a state read through
    /// `tofu state list`.
    func showText(of address: String, in root: TofuRoot) async throws(ExecError) -> String {
        try await service.showResource(address, in: root.url, context: context(for: root))
    }

    /// The `tofu state show` command for a resource, to paste in a shell
    /// in the root's folder: with `TF_WORKSPACE` when the window views a
    /// workspace, since the shell is on the folder's.
    func stateShowCommand(_ address: String, in root: TofuRoot) -> String {
        let quoted = "'" + address.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let prefix = viewed[root.path].map { "TF_WORKSPACE=\($0) " } ?? ""
        return prefix + "tofu state show " + quoted
    }

    /// Open in Terminal: `tofu state show` in a new tab in the root's
    /// folder, with the window's context (the viewed workspace included).
    func openInTerminal(_ address: String, in root: TofuRoot) {
        let context = context(for: root)
        Task { _ = await runInteractive(["tofu", "state", "show", address], context, root.url.path) }
    }

    /// The command palette's `%` (ADR 0032): `tofu` with `arguments` in a
    /// new terminal tab, in the shown root's folder (the project's when
    /// there is no root) with that root's context. `runInteractive`
    /// refuses the changing commands (ADR 0029).
    func runInTerminal(_ arguments: [String]) {
        let root = selectedRoot
        let rootContext = root.map { self.context(for: $0) } ?? baseContext()
        let folder = root?.url.path ?? project?.path ?? ""
        Task { _ = await runInteractive(["tofu"] + arguments, rootContext, folder) }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: State search

    /// The title bar's State scope: searches every root's state in its
    /// current workspace, loading states that aren't yet (ADR 0028).
    /// Called as the query changes; empty clears the results.
    func searchStates(_ text: String) {
        searchTask?.cancel()
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            search = nil
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if !hasFoundRoots, let project {
                detect(root: project)
                await detectTask?.value
            }
            runSearch(query)
            // Load what isn't loaded, one root at a time; each finished
            // load runs the search again (`loadState`).
            for root in roots where status(of: root).initStatus == .ready {
                guard !Task.isCancelled else { return }
                _ = await loadedState(root)
            }
        }
    }

    /// Matches `query` in every loaded state now.
    private func runSearch(_ query: String) {
        let parsed = TofuStateQuery(query)
        var groups: [TofuStateSearchResult.Group] = []
        for root in roots {
            let key = key(for: root)
            var group = TofuStateSearchResult.Group(root: root, workspace: key.workspace)
            if status(of: root).initStatus != .ready {
                group.note = "Needs tofu init"
            } else {
                switch states[key] {
                case .loaded(let state, _):
                    group.state = state
                    group.matches = TofuStateSearch.matches(in: state, query: parsed, limit: 500)
                    if group.matches.isEmpty { continue }
                case .loading, nil:
                    group.note = "Loading state…"
                case .failed(let error):
                    group.note = error.summary
                case .needsInit:
                    group.note = "Needs tofu init"
                }
            }
            groups.append(group)
        }
        search = TofuStateSearchResult(query: query, groups: groups)
    }
}

/// The State scope's results.
struct TofuStateSearchResult {
    struct Group: Identifiable {
        let root: TofuRoot
        let workspace: String
        var state: TofuState?
        var matches: [TofuStateMatch] = []
        /// Why there are no matches to show (loading, failed, init).
        var note: String?

        var id: String { root.path }
    }

    let query: String
    let groups: [Group]

    var matchCount: Int { groups.reduce(0) { $0 + $1.matches.count } }
    var isLoading: Bool { groups.contains { $0.note == "Loading state…" } }
}

// MARK: - Resource detail

/// The resource shown in the editor area: its object from the state in the
/// JSON inspector with sensitive values masked, or for a state read
/// through `tofu state list`, the text of `tofu state show`.
@MainActor @Observable final class TofuResourceDetail: Identifiable {
    let resource: TofuStateResource
    let root: TofuRoot
    let workspace: String
    /// The inspector over the state document, when there is one.
    let inspector = JSONInspectorModel()
    /// Where the block is declared, once found.
    private(set) var source: TofuSourceLocator.Location?
    /// `tofu state show` output, for states without JSON.
    private(set) var text: String?
    private(set) var textError: ExecError?

    @ObservationIgnored private weak var store: TofuStore?

    nonisolated let id: String

    init(resource: TofuStateResource, root: TofuRoot, workspace: String, state: TofuState, store: TofuStore) {
        id = root.path + "|" + workspace + "|" + resource.address
        self.resource = resource
        self.root = root
        self.workspace = workspace
        self.store = store
        stateReloaded(state)
        let address = resource.parts
        let url = root.url
        Task {
            source = await Task.detached(priority: .utility) {
                TofuSourceLocator.locate(address, root: url)
            }.value
        }
    }

    /// Fills the inspector from `state` (or re-reads it after Reload State).
    func stateReloaded(_ state: TofuState?) {
        guard let state, let current = state.resource(at: resource.address) else { return }
        if let node = state.node(of: current), let document = state.document {
            let mask = SensitiveMask(resource: node)
            inspector.show(document, root: node, mask: JSONInspectorModel.Mask(
                isHidden: { path in path.first == .key("values") && mask.isSensitive(Array(path.dropFirst())) },
                containsHidden: { path in
                    if path.isEmpty { return mask.containsSensitive([]) }
                    return path.first == .key("values") && mask.containsSensitive(Array(path.dropFirst()))
                }))
        } else if text == nil {
            Task { await loadText() }
        }
    }

    private func loadText() async {
        guard let store else { return }
        do {
            text = try await store.showText(of: resource.address, in: root)
        } catch {
            textError = error
        }
    }

    func openSource() {
        guard let source else { return }
        store?.openSource(source.file, source.line)
    }

    var sourceLabel: String? {
        guard let source else { return nil }
        let path = source.file.path.hasPrefix(root.url.path + "/")
            ? String(source.file.path.dropFirst(root.url.path.count + 1)) : source.file.lastPathComponent
        return "\(path):\(source.line)"
    }
}
