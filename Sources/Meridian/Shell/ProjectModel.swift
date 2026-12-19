import AppKit
import MeridianCore
import MeridianFormats
import MeridianTofu
import os
import SwiftUI

/// Everything one project window knows: its folder, the remembered layout
/// and choices (`ProjectState`), the shared `.meridian.toml`, the feature
/// stores, and the `ExecutionContext` every command in this window runs with.
///
/// `AppModel` creates one per window and keeps it while the window is open,
/// so menus (through `FocusedValues.project`) and the window itself all talk
/// to the same instance.
@MainActor
@Observable
final class ProjectModel {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "project")
    /// How long state changes settle before they are written. Dragging a
    /// pane separator changes a width many times a second.
    private static let saveDelay: Duration = .milliseconds(500)

    /// The folder (and window instance) this model belongs to.
    let ref: ProjectRef

    /// Remembered per-project state. Every change schedules a debounced save.
    var state: ProjectState {
        didSet {
            guard state != oldValue else { return }
            scheduleSave()
            if state.showIgnored != oldValue.showIgnored {
                updateFileVisibility()
            }
        }
    }

    /// The parsed `.meridian.toml`, or `.empty` when absent or broken.
    private(set) var config: ProjectConfig = .empty
    /// Problems in `.meridian.toml`, shown in a banner until dismissed.
    private(set) var configProblems: [ProjectConfig.Problem] = []
    /// Whether the user closed the banner for the current problems. A reload
    /// that finds different problems shows it again.
    var configBannerDismissed = false

    // MARK: Feature stores

    let files: FilesStore
    let editor: EditorStore
    let git = GitStore()
    let problems = ProblemsStore()
    let tofu = TofuStore()
    let aws = AWSStore()
    let terminal: TerminalStore
    let lint: LintStore

    @ObservationIgnored private let stateStore: ProjectStateStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// The window, once its views are in it; for sheets and the close guard.
    @ObservationIgnored private(set) weak var window: NSWindow?
    @ObservationIgnored private var closeGuard: WindowCloseGuard?

    init(ref: ProjectRef, settings: AppSettings, stateStore: ProjectStateStore = ProjectStateStore()) {
        self.ref = ref
        self.stateStore = stateStore
        let state = stateStore.load(for: ref.path)
        self.state = state
        files = FilesStore(root: ref.url)
        editor = EditorStore(root: ref.url, settings: settings)
        editor.restoreTabs(state.openFiles, selected: state.selectedFile)
        terminal = TerminalStore(root: ref.path, settings: settings)
        lint = LintStore(root: ref.url, settings: settings)
        reloadConfig()
        git.context = { [weak self] in self?.executionContext ?? ExecutionContext() }
        git.runInteractive = { [weak self] command in await self?.terminal.runInteractive(command) ?? 1 }
        git.isPaneVisible = { [weak self] in self?.isGitPaneShowing ?? false }
        git.showPane = { [weak self] in self?.show(.git) }
        git.openPowerMenu = { [weak self] in self?.files.openSearch($0) }
        git.openFile = { [weak self] path in
            self?.git.closeDetail()
            self?.editor.open(path)
        }
        let name = ref.name
        git.notify = { title, body in
            Notifier.post(title: title, body: "\(name) · \(body)", enabled: settings.notifyInBackground,
                          appIsActive: NSApp.isActive)
        }
        git.pullRebases = { settings.gitPullRebase }
        editor.contextMenuItems = { [weak self] buffer in
            guard let self else { return [] }
            var items = self.formatMenuItems(for: buffer)
            if self.git.isRepository {
                let git = self.git
                if !items.isEmpty { items.append(.separator()) }
                items.append(MenuTarget.item("Show File History") { git.showHistory(of: buffer.url) })
            }
            return items
        }
        editor.analysisChanged = { [weak self] buffer in self?.updateProblems(of: buffer) }
        git.start(root: ref.url)
        // The work tree's changes reach git through the tree's FSEvents stream.
        files.onChange = { [weak self] batch, touchesWorkTree in
            guard let self else { return }
            if touchesWorkTree { git.workTreeChanged() }
            filesChanged(batch)
        }
        // The text search reads unsaved tabs as they are, so a replace
        // finds what the editor shows (ADR 0027).
        files.unsavedTexts = { [weak self] in
            guard let self else { return [:] }
            return Dictionary(editor.dirtyBuffers.compactMap { buffer in buffer.text.map { (buffer.path, $0) } },
                              uniquingKeysWith: { first, _ in first })
        }
        wireTofu(settings: settings)
        wireLint()
        terminal.context = { [weak self] in self?.executionContext ?? ExecutionContext() }
        terminal.showPanel = { [weak self] in self?.showTerminal() }
        terminal.isPanelVisible = { [weak self] in self?.isSidePaneVisible ?? false }
        files.start(
            visibility: FileVisibility(
                // Dotfiles always show (`.git` and `.DS_Store` never do).
                showHidden: true,
                showIgnored: state.showIgnored,
                excludes: FileVisibility.builtInExcludes + config.filesExclude
            ),
            context: { [weak self] in self?.executionContext ?? ExecutionContext() }
        )
        trackOpenTabs()
    }

    // MARK: OpenTofu

    /// Connects the OpenTofu store to the window: its context, terminals,
    /// the saved selections and the editor (Phase 10).
    private func wireTofu(settings: AppSettings) {
        tofu.restore(viewed: state.tofuWorkspaces, root: state.tofuRoot)
        tofu.baseContext = { [weak self] in self?.executionContext ?? ExecutionContext() }
        tofu.runInteractive = { [weak self] command, context, directory in
            await self?.terminal.runInteractive(command, context: context, in: directory) ?? 1
        }
        tofu.persist = { [weak self] viewed, root in
            self?.state.tofuWorkspaces = viewed
            self?.state.tofuRoot = root
        }
        tofu.configuredRoots = { [weak self] in self?.config.tofuRoots ?? [] }
        tofu.openSource = { [weak self] url, line in
            guard let self else { return }
            self.tofu.closeDetail()
            let path = self.editor.path(for: url)
            self.editor.open(path)
            self.editor.buffer(for: path)?.reveal(line: line, column: 1)
        }
        tofu.showsDetail = { [weak self] in self?.git.closeDetail() }
        wireTofuChecks(settings: settings)
        tofu.detect(root: ref.url)
    }

    /// Validate, fmt and plan (Phase 11): validation results reach the
    /// Problems store and the editor's gutter, fmt saves and reloads open
    /// buffers, saving can validate and format, and plans notify.
    private func wireTofuChecks(settings: AppSettings) {
        tofu.validated = { [weak self] root, byFile in self?.showValidation(of: root, byFile) }
        tofu.showProblems = { [weak self] in
            guard let self else { return }
            // A validation covers the whole root, so its popup does too.
            StatusMenuPopup.toggle(from: problems.anchor.view,
                                   sections: ProblemsPopup.sections(self, includesValidation: true))
        }
        tofu.showPane = { [weak self] in self?.show(.tofu) }
        tofu.openPowerMenu = { [weak self] in self?.files.openSearch($0) }
        tofu.unsavedFiles = { [weak self] urls in
            guard let self else { return [] }
            return urls.compactMap { url in editor.buffer(for: editor.path(for: url)).flatMap { $0.isDirty ? $0.name : nil } }
        }
        tofu.saveFiles = { [weak self] urls in
            guard let self else { return false }
            return urls.allSatisfy { url in
                guard let buffer = editor.buffer(for: editor.path(for: url)), buffer.isDirty else { return true }
                return editor.save(buffer)
            }
        }
        tofu.reloadFiles = { [weak self] urls in
            guard let self else { return }
            for url in urls {
                if let buffer = editor.buffer(for: editor.path(for: url)), !buffer.isDirty { buffer.reloadFromDisk() }
            }
        }
        let name = ref.name
        tofu.notify = { title, body in
            Notifier.post(title: title, body: "\(name) · \(body)", enabled: settings.notifyInBackground,
                          appIsActive: NSApp.isActive)
        }
        editor.externalDiagnostics = { [weak self] path in
            self?.externalDiagnostics(for: path) ?? []
        }
        editor.didSave = { [weak self] buffer in
            guard let self else { return }
            lint.saved(buffer)
            guard settings.tofuValidateOnSave, Self.isTofuFile(buffer.url) else { return }
            tofu.validate(file: buffer.url, showsResult: false)
        }
        editor.toolFormatter = { [weak self] buffer in
            guard let self, Self.isFormattableTofuFile(buffer.url) else { return nil }
            let tofu = tofu
            let folder = buffer.url.deletingLastPathComponent()
            return { text in
                try await tofu.service.fmt(text: text, in: folder,
                                           context: TofuService.folderContext(tofu.baseContext()))
            }
        }
        editor.formatOnSave = { [weak self] buffer in
            guard settings.tofuFormatOnSave, let formatter = self?.editor.toolFormatter(buffer) else { return nil }
            return { text in try? await formatter(text) }
        }
    }

    /// Files OpenTofu reads: configuration and variable definitions.
    static func isTofuFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return ["tf", "tofu"].contains(url.pathExtension) || name.hasSuffix(".tfvars")
            || name.hasSuffix(".tf.json") || name.hasSuffix(".tfvars.json")
    }

    /// Files `tofu fmt` formats: HCL configuration and `.tfvars`, not JSON.
    static func isFormattableTofuFile(_ url: URL) -> Bool {
        ["tf", "tofu", "tfvars"].contains(url.pathExtension)
    }

    /// Paths each root's last validation filed problems under, so the next
    /// one replaces them (a fixed file drops out).
    @ObservationIgnored private var validatedPaths: [String: Set<String>] = [:]

    /// A root's `tofu validate` finished: its problems replace the root's
    /// previous ones in the Problems store and the open buffers' gutters.
    private func showValidation(of root: TofuRoot, _ byFile: [URL: [Diagnostic]]) {
        let byPath = Dictionary(byFile.map { (editor.path(for: $0.key), $0.value) }, uniquingKeysWith: +)
        for path in validatedPaths[root.path] ?? [] where byPath[path] == nil {
            problems.set([], for: path, from: .tofu)
        }
        for (path, diagnostics) in byPath {
            problems.set(diagnostics, for: path, from: .tofu)
        }
        validatedPaths[root.path] = Set(byPath.keys)
        for buffer in editor.tabs {
            buffer.externalDiagnostics = externalDiagnostics(for: buffer.path)
        }
    }

    /// The problems a buffer shows besides its own YAML/JSON check: the
    /// last `tofu validate` and the linters.
    private func externalDiagnostics(for path: String) -> [Diagnostic] {
        problems.diagnostics(for: path, from: .tofu) + problems.diagnostics(for: path, from: .lint)
    }

    // MARK: Linters

    /// Connects the linters (ADR 0031) to the editor's buffers, and their
    /// results to the Problems store and the editor's squiggles.
    private func wireLint() {
        lint.context = { [weak self] in self?.executionContext ?? ExecutionContext() }
        lint.openBuffers = { [weak self] in self?.editor.tabs ?? [] }
        lint.publish = { [weak self] path, diagnostics in
            guard let self else { return }
            problems.set(diagnostics, for: path, from: .lint)
            editor.buffer(for: path)?.externalDiagnostics = externalDiagnostics(for: path)
        }
        editor.textLoaded = { [weak self] buffer in self?.lint.loaded(buffer) }
        editor.textEdited = { [weak self] buffer in self?.lint.edited(buffer) }
        editor.didClose = { [weak self] buffer in self?.lint.closed(buffer) }
        lint.isShowing = { [weak self] buffer in self?.editor.selectedID == buffer.id }
        editor.selectionChanged = { [weak self] buffer in self?.lint.selected(buffer) }
    }

    // MARK: Problems

    /// The path each buffer's problems are filed under, to move them when
    /// its tab follows a rename.
    @ObservationIgnored private var problemPaths: [Buffer.ID: String] = [:]

    /// A buffer's latest check (or its closing) reaches the status bar's
    /// counts and the Problems popup.
    private func updateProblems(of buffer: Buffer) {
        if let old = problemPaths[buffer.id], old != buffer.path { problems.remove(old) }
        problemPaths[buffer.id] = buffer.path
        problems.set(buffer.diagnostics, for: buffer.path)
    }

    /// The work tree changed: re-reads the config when the project folder
    /// did, and OpenTofu's roots when the change can touch them.
    private func filesChanged(_ batch: DirectoryWatcher.Batch?) {
        guard let batch, batch.subtrees.isEmpty else {
            reloadConfigIfChanged()
            tofu.filesChanged(in: nil)
            return
        }
        if batch.directories.contains("") { reloadConfigIfChanged() }
        tofu.filesChanged(in: batch.directories)
    }

    /// Format › Validate: checks the selected file now, then opens the
    /// Problems popup, which says "No problems" when there are none. For an
    /// OpenTofu file that is `tofu validate` of its root (Phase 11).
    func validateSelected() {
        guard let buffer = editor.selected, buffer.content == .text else { return }
        if Self.isTofuFile(buffer.url), tofu.root(containing: buffer.url) != nil {
            if buffer.isDirty { editor.save(buffer) }
            tofu.validate(file: buffer.url, showsResult: true)
            return
        }
        guard buffer.dataFormat != nil else { return }
        Task {
            await buffer.analyzeNow()
            StatusMenuPopup.toggle(from: problems.anchor.view, sections: ProblemsPopup.sections(self))
        }
    }

    /// Go › Go to Key (Shift-Command-O), for the selected YAML or JSON tab.
    func showKeyFinder() {
        guard let buffer = editor.selected, let format = buffer.dataFormat, buffer.content == .text,
              !buffer.isInspecting, let view = buffer.editorView, let text = buffer.text else { return }
        KeyFinder.present(over: view, format: format, text: text,
                          documents: buffer.analysis?.documents ?? []) { [weak view] entry in
            view?.goTo(line: entry.line, column: entry.column)
        }
    }

    /// The Format commands at the top of a YAML or JSON file's context menu.
    private func formatMenuItems(for buffer: Buffer) -> [NSMenuItem] {
        guard let format = buffer.dataFormat, buffer.content == .text else { return [] }
        let editor = editor
        var items = [MenuTarget.item(EditorStore.FormatCommand.format.title) { editor.run(.format) }]
        switch format {
        case .json: items.append(MenuTarget.item(EditorStore.FormatCommand.minify.title) { editor.run(.minify) })
        case .yaml: break
        }
        items.append(MenuTarget.item("Go to Key…") { [weak self] in self?.showKeyFinder() })
        if format == .json {
            items.append(MenuTarget.item("Inspect JSON") { buffer.toggleInspecting() })
        }
        return items
    }

    /// Stops background work (file watchers, recovery) when the window closes.
    func close() {
        files.stop()
        git.stop()
        tofu.stop()
        lint.stop()
        terminal.shutdown()
        editor.shutdown()
        saveNow()
    }

    // MARK: Window

    /// Called once the window exists: sheets go on it, and closing it asks
    /// about unsaved changes first.
    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        editor.window = window
        terminal.window = window
        git.window = window
        tofu.window = window
        closeGuard = WindowCloseGuard.install(on: window) { [weak self] window in
            self?.shouldClose(window) ?? true
        }
    }

    /// The window's close button or Close Window: with unsaved changes,
    /// asks (as a sheet) and closes once they are saved or discarded.
    private func shouldClose(_ window: NSWindow) -> Bool {
        let dirty = editor.dirtyBuffers
        guard !dirty.isEmpty else {
            guard !terminal.busySessions.isEmpty else { return true }
            confirmTerminalsThenClose(window)
            return false
        }
        let single = dirty.count == 1
        SavePrompt.ask(
            single ? "Do you want to save the changes you made to “\(dirty[0].name)”?"
                   : "You have unsaved changes in \(dirty.count) files.",
            detail: (single ? "" : SavePrompt.list(dirty) + ". ") + "Your changes will be lost if you don’t save them.",
            saveTitle: single ? "Save" : "Save All", in: window
        ) { [weak self, weak window] choice in
            guard let self, let window else { return }
            switch choice {
            case .save:
                if self.editor.saveAll() { self.confirmTerminalsThenClose(window) }
            case .discard:
                self.editor.discardChanges()
                self.confirmTerminalsThenClose(window)
            case .cancel:
                break
            }
        }
        return false
    }

    /// Closes the window, first asking when programs are running in its
    /// terminal tabs (closing ends them).
    private func confirmTerminalsThenClose(_ window: NSWindow) {
        let busy = terminal.busySessions
        guard !busy.isEmpty else {
            window.close()
            return
        }
        let alert = NSAlert()
        alert.messageText = busy.count == 1
            ? "Terminate “\(busy[0].runningCommand ?? busy[0].title)” and close the window?"
            : "Terminate the processes in \(busy.count) terminal tabs and close the window?"
        alert.informativeText = "Closing the window ends " + TerminalStore.list(busy) + "."
        alert.addButton(withTitle: "Terminate")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak window] response in
            if response == .alertFirstButtonReturn { window?.close() }
        }
    }

    // MARK: Execution

    /// The scope for every subprocess this window starts (ADR 0004). The
    /// profile picked for the project wins over `.meridian.toml`'s default.
    /// The workspace is the one viewed in the OpenTofu pane's root; tofu
    /// commands for other roots use their own (`TofuStore.context(for:)`).
    var executionContext: ExecutionContext {
        ExecutionContext(
            awsProfile: state.awsProfile ?? config.awsProfile,
            tofuWorkspace: tofu.viewedWorkspace
        )
    }

    /// The AWS profile this window's commands use, for the OpenTofu pane's
    /// switcher: the chosen one, else the environment's or `default`.
    var awsProfileName: String {
        executionContext.awsProfile ?? AWSStore.environmentProfile
    }

    /// Switches this window's AWS profile; nil goes back to
    /// `.meridian.toml`'s `[aws] profile` or the environment's. Only
    /// processes Meridian starts from now on use it: running terminal tabs
    /// keep theirs and show as stale (ADR 0004). OpenTofu drops what it read
    /// with the old profile.
    func selectAWSProfile(_ name: String?) {
        let before = executionContext.awsProfile
        state.awsProfile = name
        guard executionContext.awsProfile != before else { return }
        Self.log.info("AWS profile changed")
        tofu.profileChanged()
    }

    // MARK: Layout

    /// Whether the side pane on the right shows: the current view at its
    /// top and, always, the terminal under it (ADR 0039).
    var isSidePaneVisible: Bool { state.sidebarVisible }

    /// Whether the Git pane is on screen, which is when its views refresh.
    private var isGitPaneShowing: Bool {
        state.sidebarVisible && state.sidebarMode == .git
    }

    /// Shows `mode` at the top of the side pane (its title's menu, View ›
    /// Files, Git, Tofu), bringing the pane back if it is hidden.
    func show(_ mode: ProjectState.SidebarMode) {
        state.sidebarMode = mode
        state.sidebarVisible = true
    }

    /// Command-1 to Command-4 and the Power Menu's `:tree`, `:git`,
    /// `:tofu` and `:term`: shows a view and gives it the keyboard, so its
    /// own keys work at once (ADR 0041).
    func go(to mode: ProjectState.SidebarMode) {
        show(mode)
        switch mode {
        case .files: files.focusTree()
        case .git: git.pageFocusRequest += 1
        // Not while the state is still loading: the tree would take the
        // keyboard from whatever is being typed in by then.
        case .tofu: tofu.wantsTreeFocus = tofu.currentState != nil
        }
    }

    func goToTerminal() {
        showTerminal()
        terminal.focus()
    }

    /// A name the Power Menu found: shows it in the tree and, for a file,
    /// opens it.
    func revealAndOpen(_ path: String, isDirectory: Bool) {
        if isDirectory { go(to: .files) } else { editor.open(path) }
        Task { await files.reveal(path) }
    }

    /// Makes sure the terminal is on screen, which it is whenever the side
    /// pane is.
    func showTerminal() {
        if !state.sidebarVisible { state.sidebarVisible = true }
    }

    /// View › Show/Hide Side Pane (Control-Command-S) and the pane icon
    /// at the right end of the status bar: hides the whole pane, terminal
    /// included, or shows it again as it was. Focus in the terminal moves
    /// to the editor rather than going away with the pane.
    func togglePane() {
        if state.sidebarVisible && terminal.hasFocus { editor.selected?.editorView?.focus() }
        state.sidebarVisible.toggle()
    }

    /// View › Toggle Terminal Focus (Control-`): moves focus to the
    /// terminal, showing the pane if it is hidden, or from the terminal
    /// back to the editor. The terminal stays on screen either way.
    func toggleTerminalFocus() {
        if isSidePaneVisible && terminal.hasFocus {
            editor.selected?.editorView?.focus()
        } else {
            showTerminal()
            terminal.focus()
        }
    }

    /// Files › Open in Terminal Here: a new tab in the folder (a file's
    /// own folder), or the project root.
    func openTerminal(at path: String?) {
        var folder = ref.path
        if let path {
            let relative = files.isDirectory(path) ? path : FileEntry.parent(of: path)
            if !relative.isEmpty { folder = ref.url.appendingPathComponent(relative).path }
        }
        terminal.newShell(in: folder)
    }

    /// Pushes the ignored-files toggle and `[files] exclude` to the tree.
    private func updateFileVisibility() {
        files.updateVisibility(showHidden: true, showIgnored: state.showIgnored,
                               excludes: config.filesExclude)
    }

    // MARK: Files

    /// Shows a file in the preview tab (single click).
    func preview(_ path: String) {
        guard !files.isDirectory(path) else { return }
        editor.preview(path)
    }

    /// Opens a file as a permanent tab, or toggles a folder (double click,
    /// Return, Command-Down).
    func open(_ path: String) {
        if files.isDirectory(path) {
            files.toggle(path)
        } else {
            editor.open(path)
        }
    }

    /// A text search result: opens the file as a permanent tab with the
    /// caret on the match.
    func open(_ path: String, line: Int, column: Int) {
        editor.open(path)
        editor.buffer(for: path)?.reveal(line: line, column: column)
    }

    /// Whether `path` is a favorite.
    func isFavorite(_ path: String) -> Bool { state.favorites.contains(path) }

    /// Adds or removes a favorite.
    func toggleFavorite(_ path: String) {
        if let index = state.favorites.firstIndex(of: path) {
            state.favorites.remove(at: index)
        } else {
            state.favorites.append(path)
        }
    }

    // MARK: Configuration

    /// Reads `.meridian.toml` again. Called when the window opens, when it
    /// becomes active (the user may have just edited the file) and from
    /// File › Reload Project Configuration.
    func reloadConfig() {
        configDate = Self.configDate(of: ref.url)
        let loaded = ProjectConfig.load(projectRoot: ref.url)
        if loaded.problems != configProblems { configBannerDismissed = false }
        config = loaded.config
        configProblems = loaded.problems
        updateFileVisibility()
        for problem in loaded.problems {
            Self.log.notice(".meridian.toml: \(problem.description, privacy: .public)")
        }
    }

    /// When `.meridian.toml` last changed, as of the last load.
    @ObservationIgnored private var configDate: Date??

    nonisolated private static func configDate(of root: URL) -> Date? {
        try? root.appending(path: ProjectConfig.fileName)
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Loads `.meridian.toml` again only if it changed (or appeared or went
    /// away) since the last load: one `stat`, so it is cheap to call when
    /// the app becomes active or the project folder changes.
    func reloadConfigIfChanged() {
        guard configDate != .some(Self.configDate(of: ref.url)) else { return }
        reloadConfig()
    }

    // MARK: Persistence

    /// Writes the state now, cancelling any pending debounced save. Called
    /// when the window closes and when the app quits.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        do {
            try stateStore.save(state)
        } catch {
            Self.log.error("could not save project state: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Copies the editor's tabs (paths, order, selection) into `state`, so
    /// they reopen on the next launch, then re-arms itself for the next
    /// change. Renames are followed because `Buffer.path` is observed.
    /// (`withObservationTracking` rather than `Observations`, whose isolated
    /// closure crashes the 6.2 compiler.)
    private func trackOpenTabs() {
        let (paths, selected) = withObservationTracking {
            (editor.tabs.map(\.path), editor.selected?.path)
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackOpenTabs() }
        }
        state.openFiles = paths
        state.selectedFile = selected
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: ProjectModel.saveDelay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
}

// MARK: - Focus

/// The focused-value key behind `FocusedValues.project`. Written out by hand
/// because the `@Entry` macro's plugin ships with Xcode, not the Command Line
/// Tools this project builds with.
private struct FocusedProjectKey: FocusedValueKey {
    typealias Value = ProjectModel
}

extension FocusedValues {
    /// The project of the key window, for menu commands.
    var project: ProjectModel? {
        get { self[FocusedProjectKey.self] }
        set { self[FocusedProjectKey.self] = newValue }
    }
}
