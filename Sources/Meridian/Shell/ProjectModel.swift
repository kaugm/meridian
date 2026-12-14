import AppKit
import MeridianCore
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
    // Empty until their phases; created here so the window's structure is final.
    let git = GitStore()
    let problems = ProblemsStore()
    let tofu = TofuStore()
    let aws = AWSStore()
    let terminal: TerminalStore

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
        reloadConfig()
        git.context = { [weak self] in self?.executionContext ?? ExecutionContext() }
        git.runInteractive = { [weak self] command in await self?.terminal.runInteractive(command) ?? 1 }
        git.isPaneVisible = { [weak self] in self?.showsGitTab ?? false }
        git.showPane = { [weak self] in self?.show(.git) }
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
        editor.contextMenuItems = { [weak self] url in
            guard let git = self?.git, git.isRepository else { return [] }
            let target = MenuTarget { git.showHistory(of: url) }
            let item = NSMenuItem(title: "Show File History", action: #selector(MenuTarget.invoke), keyEquivalent: "")
            item.target = target
            // A menu item holds its target weakly; this keeps it alive.
            item.representedObject = target
            return [item]
        }
        git.start(root: ref.url)
        // The work tree's changes reach git through the tree's FSEvents stream.
        files.onChange = { [weak self] in self?.git.workTreeChanged() }
        tofu.detect(root: ref.url)
        terminal.context = { [weak self] in self?.executionContext ?? ExecutionContext() }
        terminal.showPanel = { [weak self] in self?.showTerminal() }
        terminal.hidePanel = { [weak self] in self?.state.terminalVisible = false }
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

    /// Stops background work (file watchers, recovery) when the window closes.
    func close() {
        files.stop()
        git.stop()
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
    var executionContext: ExecutionContext {
        ExecutionContext(
            awsProfile: state.awsProfile ?? config.awsProfile,
            tofuWorkspace: state.tofuWorkspace
        )
    }

    // MARK: Layout

    /// Whether the side pane on the right shows: it does while the mode's
    /// content or the terminal does. Only one of them shows at a time, and
    /// it fills the pane (ADR 0007).
    var isSidePaneVisible: Bool {
        state.sidebarVisible || state.terminalVisible
    }

    /// Whether the pane's title row has a Source Control tab: only while
    /// the Git pane shows (the status bar's branch, Command-2), so the
    /// Explorer's tab is always the first and the file tree is one click
    /// away (ADR 0017).
    var showsGitTab: Bool {
        state.sidebarVisible && state.sidebarMode == .git
    }

    /// Whether the pane's title row has an OpenTofu tab: in projects with
    /// OpenTofu configuration, and whenever the mode shows (Command-3) so
    /// what the pane shows always has a tab.
    var showsTofuTab: Bool {
        tofu.hasConfiguration || (state.sidebarVisible && state.sidebarMode == .tofu)
    }

    /// Fills the side pane with `mode`, in place of the terminal if that was
    /// showing.
    func show(_ mode: ProjectState.SidebarMode) {
        state.sidebarMode = mode
        state.sidebarVisible = true
        state.terminalVisible = false
    }

    /// Fills the side pane with the terminal, in place of the mode's content.
    func showTerminal() {
        state.terminalVisible = true
        state.sidebarVisible = false
    }

    /// View › Files, Git, Tofu (Command-1…3): shows `mode`, or hides the pane when
    /// `mode` is already showing, as VS Code's activity bar does.
    func toggle(_ mode: ProjectState.SidebarMode) {
        if state.sidebarVisible && state.sidebarMode == mode {
            state.sidebarVisible = false
        } else {
            show(mode)
        }
    }

    /// Whether the pane showed the terminal when it was last hidden, so
    /// showing it again brings back the same content. Not saved: a window
    /// that opens with the pane hidden shows the mode first.
    @ObservationIgnored private var hiddenPaneShowedTerminal = false

    /// View › Show/Hide Side Pane (Control-Command-S) and the
    /// `sidebar.right` button at the top right of the pane (or of the
    /// title bar while the pane is hidden): hides the whole pane, or shows
    /// it again with what it showed before (ADR 0015).
    func togglePane() {
        if isSidePaneVisible {
            hiddenPaneShowedTerminal = state.terminalVisible
            state.sidebarVisible = false
            state.terminalVisible = false
        } else if hiddenPaneShowedTerminal {
            showTerminal()
        } else {
            show(state.sidebarMode)
        }
    }

    /// View › Toggle Terminal (Control-`): shows the terminal and focuses
    /// it, or, when the terminal already has focus, hides the pane and
    /// returns to the editor.
    func toggleTerminalFocus() {
        if state.terminalVisible && terminal.hasFocus {
            state.terminalVisible = false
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

    /// View › Show/Hide Terminal (Command-J): the terminal fills the side
    /// pane, or the pane hides.
    func toggleTerminalPane() {
        if state.terminalVisible {
            state.terminalVisible = false
        } else {
            showTerminal()
        }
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
        let loaded = ProjectConfig.load(projectRoot: ref.url)
        if loaded.problems != configProblems { configBannerDismissed = false }
        config = loaded.config
        configProblems = loaded.problems
        updateFileVisibility()
        for problem in loaded.problems {
            Self.log.notice(".meridian.toml: \(problem.description, privacy: .public)")
        }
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
