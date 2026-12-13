import Foundation
import MeridianCore
import os
import SwiftUI

/// Everything one project window knows: its folder, the remembered layout
/// and choices (`ProjectState`), the shared `.meridian.toml`, the feature
/// stores, and the `ExecutionContext` every command in this window runs with.
///
/// `AppModel` creates one per window and keeps it while the window is open,
/// so menus (through `FocusedValues.project`), the menu bar extra and the
/// window itself all talk to the same instance.
@MainActor
@Observable
final class ProjectModel {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "project")
    /// How long state changes settle before they are written. Dragging the
    /// panel divider changes the height many times a second.
    private static let saveDelay: Duration = .milliseconds(500)

    /// The folder (and window instance) this model belongs to.
    let ref: ProjectRef

    /// Remembered per-project state. Every change schedules a debounced save.
    var state: ProjectState {
        didSet {
            guard state != oldValue else { return }
            scheduleSave()
            if state.showHidden != oldValue.showHidden || state.showIgnored != oldValue.showIgnored {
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

    /// The sidebar width when the window opened. `NavigationSplitView` only
    /// takes an ideal width up front, and feeding the live width back in
    /// while the user drags would fight the drag.
    let initialSidebarWidth: Double

    // MARK: Feature stores

    let files: FilesStore
    let editor: EditorStore
    // Empty until their phases; created here so the window's structure is final.
    let git = GitStore()
    let tofu = TofuStore()
    let aws = AWSStore()
    let terminal = TerminalStore()

    @ObservationIgnored private let stateStore: ProjectStateStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(ref: ProjectRef, stateStore: ProjectStateStore = ProjectStateStore()) {
        self.ref = ref
        self.stateStore = stateStore
        let state = stateStore.load(for: ref.path)
        self.state = state
        self.initialSidebarWidth = state.sidebarWidth
        files = FilesStore(root: ref.url)
        editor = EditorStore(root: ref.url)
        reloadConfig()
        files.start(
            visibility: FileVisibility(
                showHidden: state.showHidden,
                showIgnored: state.showIgnored,
                excludes: FileVisibility.builtInExcludes + config.filesExclude
            ),
            context: { [weak self] in self?.executionContext ?? ExecutionContext() }
        )
    }

    /// Stops background work (the file watcher) when the window closes.
    func close() {
        files.stop()
        saveNow()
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

    /// Switches the sidebar to `mode`, showing the sidebar if it was hidden
    /// (View › Files…AWS, Command-1…4).
    func show(_ mode: ProjectState.SidebarMode) {
        state.sidebarMode = mode
        state.sidebarVisible = true
    }

    /// View › Show/Hide Bottom Panel (Command-J).
    func toggleBottomPanel() {
        state.bottomPanelVisible.toggle()
    }

    /// Pushes the hidden/ignored toggles and `[files] exclude` to the tree.
    private func updateFileVisibility() {
        files.updateVisibility(showHidden: state.showHidden, showIgnored: state.showIgnored,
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
