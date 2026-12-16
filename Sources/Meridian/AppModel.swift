import AppKit
import MeridianCore
import os
import SwiftUI

/// App-wide state shared by every window: settings, the open project windows
/// and their `ProjectModel`s, the recent-projects list, tool lookup, and the
/// bridge from AppKit events to SwiftUI's window actions.
///
/// SwiftUI only hands out `openWindow` and `dismissWindow` inside views and
/// menu commands, but `mrd` requests and Dock drops arrive at the app
/// delegate. Every scene view therefore registers its actions here
/// (`registeringWindowActions`), and so does the menu bar
/// (`MeridianMenus`), which exists even when no window does: a launch
/// by a `meridian://` URL presents no window at all, because SwiftUI skips
/// its launch window for an incoming URL that no scene claims. Requests that
/// arrive before either has registered wait in `pending`.
@MainActor
@Observable
final class AppModel {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "app")

    /// Preferences from the Settings window.
    let settings = AppSettings()
    /// Where git, tofu and aws are, for empty states and Settings › Tools.
    let tools = ToolStatusStore()

    /// Folders opened recently, newest first.
    private(set) var recents: RecentProjects
    /// Project windows currently on screen.
    private(set) var openProjects: [ProjectRef] = []
    /// Names (never values) of AWS credential variables set in the shell that
    /// last ran `mrd`. They would override a chosen profile, so the toolbar
    /// warns about them; `Exec` strips them once a profile is chosen (ADR 0004).
    private(set) var environmentCredentialNames: [String] = []
    /// The outcome of Debug › Run git --version, shown in its own window.
    private(set) var execCheck: ExecCheck?

    @ObservationIgnored private var projectModels: [ProjectRef: ProjectModel] = [:]
    @ObservationIgnored private var openWindowAction: OpenWindowAction?
    /// The menu bar's `openWindow`, used while no window has lent its own.
    @ObservationIgnored private var menuOpenWindowAction: OpenWindowAction?
    @ObservationIgnored private var dismissWindowAction: DismissWindowAction?
    @ObservationIgnored private var pending: [LaunchRequest] = []
    /// Whether a folder was asked for (`mrd`, Dock drop, arguments, a menu)
    /// since launch; if so, launching doesn't also reopen the last folder.
    @ObservationIgnored private var hasOpenRequest = false
    /// Set at a launch with nothing to open: once the first window is up,
    /// reopen the most recent folder unless a window was restored.
    @ObservationIgnored private var reopensMostRecent = false

    init() {
        recents = RecentProjects.load(from: AppPaths.recentsFile)
        environmentCredentialNames = ExecutionContext.credentialVariableNames(
            in: ProcessInfo.processInfo.environment.keys
        )
        startExec()
        applyTheme()
    }

    // MARK: Appearance

    /// Pins the whole app to the theme chosen in Settings › General, then
    /// re-arms itself for the next change (ADR 0034). Every colour in
    /// `Ayu` and `PaneStyle` is dynamic, so setting `NSApp.appearance`
    /// recolours open windows, popups and the terminal at once; the
    /// system's own light or dark setting no longer matters.
    private func applyTheme() {
        let theme = withObservationTracking {
            settings.theme
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyTheme() }
        }
        NSApplication.shared.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
    }

    // MARK: Exec

    /// Starts the login-shell `PATH` capture and keeps `Exec`'s tool
    /// overrides in step with Settings › Tools.
    private func startExec() {
        Task { await Exec.shared.warmUp() }
        applyToolPaths()
    }

    /// Pushes the current tool paths to `Exec`, then re-arms itself to run
    /// again the next time they change. (`withObservationTracking` rather than
    /// `Observations`, whose isolated closure crashes the 6.2 compiler here.)
    private func applyToolPaths() {
        let paths = withObservationTracking {
            settings.toolPaths
        } onChange: { [weak self] in
            Task { @MainActor in self?.applyToolPaths() }
        }
        Task {
            await Exec.shared.setOverrides(paths)
            await tools.invalidate()
        }
    }

    /// Debug › Run git --version: runs git through `Exec` and shows the
    /// outcome, which proves the login-shell `PATH` capture when the app was
    /// started from Finder (Phase 01 acceptance).
    func runExecCheck() {
        execCheck = ExecCheck(state: .running, searchPath: [])
        windowOpener?(id: WindowID.execCheck)
        Task {
            let state = await Self.gitVersionState()
            execCheck = ExecCheck(state: state, searchPath: await Exec.shared.searchPath())
        }
    }

    /// Runs `git --version` and wraps the outcome for `ExecCheckView`.
    private nonisolated static func gitVersionState() async -> ExecCheck.State {
        do {
            return .succeeded(try await Exec.shared.run("git", ["--version"]))
        } catch {
            return .failed(error)
        }
    }

    // MARK: Window actions

    /// Stores a view's window actions (any view's work: they act app-wide),
    /// then handles requests that arrived before there was one.
    func register(openWindow: OpenWindowAction, dismissWindow: DismissWindowAction) {
        openWindowAction = openWindow
        dismissWindowAction = dismissWindow
        let waiting = pending
        pending.removeAll()
        waiting.forEach(open)
        if reopensMostRecent {
            reopensMostRecent = false
            Task { @MainActor in
                // Restored windows appear in the same pass as the first one;
                // give them a moment so the folder doesn't open twice.
                try? await Task.sleep(for: .milliseconds(250))
                if !hasOpenRequest && openProjects.isEmpty { openMostRecent() }
            }
        }
    }

    /// Stores the menu bar's `openWindow`, then handles requests that
    /// arrived before it. This is what opens the first window when the app
    /// is launched by a URL and SwiftUI presents no window of its own.
    /// Launch-time reopening of the last folder still waits for a window
    /// (`register`), so restored windows are seen first.
    func registerMenu(openWindow: OpenWindowAction) {
        menuOpenWindowAction = openWindow
        guard openWindowAction == nil else { return }
        let waiting = pending
        pending.removeAll()
        waiting.forEach(open)
    }

    /// A window's `openWindow`, or the menu bar's before any window exists.
    private var windowOpener: OpenWindowAction? {
        openWindowAction ?? menuOpenWindowAction
    }

    // MARK: Opening projects

    /// Opens the folder in `request`: focuses its window when it is already
    /// open, unless `newWindow` asks for another one.
    func open(_ request: LaunchRequest) {
        hasOpenRequest = true
        guard let openWindow = windowOpener else {
            pending.append(request)
            return
        }
        if let path = request.callerPATH {
            Task {
                await Exec.shared.setCallerPATH(path)
                await tools.invalidate()
            }
        }
        let credentials = ExecutionContext.credentialVariableNames(in: request.awsVariableNames)
        if !credentials.isEmpty { environmentCredentialNames = credentials }

        let path = ProjectRef.canonicalPath(request.path)
        guard ProjectRef.isDirectory(path) else {
            recents.remove(path)
            saveRecents()
            showError("“\(ProjectRef.abbreviate(path))” is not a folder that exists.")
            return
        }

        let windows = openProjects.filter { $0.path == path }
        let ref: ProjectRef
        if let existing = windows.first, !request.newWindow {
            ref = existing
        } else {
            let next = (windows.map(\.instance).max() ?? -1) + 1
            ref = ProjectRef(path: path, instance: next)
        }
        openWindow(value: ref)
        NSApp.activate()

        recents.add(path)
        saveRecents()
        NSDocumentController.shared.noteNewRecentDocumentURL(ref.url)
    }

    /// Opens a folder from the recents list or the welcome window.
    func open(path: String) {
        open(LaunchRequest(path: path))
    }

    /// File › Open Recent and Open Folder…: opens the folder in place of the frontmost
    /// project window, so picking a recent folder never adds a window. The
    /// current window closes first, through its close guard; if the user
    /// cancels that (unsaved changes), nothing opens.
    /// `window` is the project window to replace; it defaults to the key
    /// window, and Open Folder… passes the one that was key before its panel.
    func open(path: String, replacing current: ProjectRef?, window: NSWindow? = NSApp.keyWindow) {
        let target = ProjectRef.canonicalPath(path)
        if let current, current.path != target, !openProjects.contains(where: { $0.path == target }),
           let window {
            window.performClose(nil)
            guard !window.isVisible else { return }
        }
        open(path: path)
    }

    /// File › Open Folder…: asks for a folder, then opens it in place of
    /// `current`'s window (see `open(path:replacing:window:)`).
    func showOpenPanel(replacing current: ProjectRef? = nil) {
        let window = NSApp.keyWindow
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose a project folder"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.open(path: url.path, replacing: current, window: window) }
        }
    }

    /// Shows the welcome window (Window menu, or no folder to reopen).
    func showWelcome() {
        windowOpener?(id: WindowID.welcome)
    }

    /// Opens the most recently opened folder that still exists, like an
    /// editor reopening its last workspace; with none, shows the welcome
    /// window. Used at launch and for a Dock click with no window open.
    func openMostRecent() {
        if let path = recents.paths.first(where: ProjectRef.isDirectory) {
            open(path: path)
        } else {
            showWelcome()
        }
    }

    /// At launch with nothing to open: reopens the most recent folder once
    /// the first window (the welcome window or a restored project window)
    /// has lent its window actions, unless macOS restored project windows
    /// or a `meridian://` URL from `mrd` arrived meanwhile.
    func openMostRecentAtLaunch() {
        if openWindowAction == nil {
            reopensMostRecent = true
        } else if !hasOpenRequest && openProjects.isEmpty {
            openMostRecent()
        }
    }

    /// File › Open Recent › Clear Menu.
    func clearRecents() {
        recents.clear()
        saveRecents()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    // MARK: Window bookkeeping

    /// The model for `ref`'s window, created on first use. Window views ask
    /// for it while building their body, so it exists before `onAppear`.
    func projectModel(for ref: ProjectRef) -> ProjectModel {
        if let model = projectModels[ref] { return model }
        let model = ProjectModel(ref: ref, settings: settings)
        projectModels[ref] = model
        return model
    }

    /// The model for `ref` if its window is open (the benchmark's hook).
    func existingProjectModel(for ref: ProjectRef) -> ProjectModel? {
        projectModels[ref]
    }

    /// A project window appeared: track it and get the welcome window out of the way.
    func projectWindowAppeared(_ ref: ProjectRef) {
        if !openProjects.contains(ref) { openProjects.append(ref) }
        dismissWindowAction?(id: WindowID.welcome)
    }

    /// A project window closed: save its state and let its model go.
    func projectWindowDisappeared(_ ref: ProjectRef) {
        openProjects.removeAll { $0 == ref }
        projectModels.removeValue(forKey: ref)?.close()
    }

    /// Before quitting: with unsaved changes anywhere, asks once for all
    /// windows whether to save them.
    func reviewChangesBeforeQuit() -> NSApplication.TerminateReply {
        let models = Array(projectModels.values)
        let dirty = models.flatMap { $0.editor.dirtyBuffers }
        guard !dirty.isEmpty else { return confirmTerminalsBeforeQuit(models) }
        let single = dirty.count == 1
        let alert = SavePrompt.alert(
            single ? "Do you want to save the changes you made to “\(dirty[0].name)”?"
                   : "You have unsaved changes in \(dirty.count) files.",
            detail: (single ? "" : SavePrompt.list(dirty) + ". ") + "Your changes will be lost if you don’t save them.",
            saveTitle: single ? "Save" : "Save All")
        switch SavePrompt.choice(for: alert.runModal()) {
        case .save:
            return models.allSatisfy { $0.editor.saveAll() } ? confirmTerminalsBeforeQuit(models) : .terminateCancel
        case .discard:
            models.forEach { $0.editor.discardChanges() }
            return confirmTerminalsBeforeQuit(models)
        case .cancel:
            return .terminateCancel
        }
    }

    /// With programs running in terminal tabs, asks before quitting ends them.
    private func confirmTerminalsBeforeQuit(_ models: [ProjectModel]) -> NSApplication.TerminateReply {
        let busy = models.flatMap { $0.terminal.busySessions }
        guard !busy.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Meridian and terminate running processes?"
        alert.informativeText = "Quitting ends " + TerminalStore.list(busy) + "."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        models.forEach { $0.terminal.shutdown() }
        return .terminateNow
    }

    /// Saves every open project's state; the app is quitting.
    func saveAllProjects() {
        projectModels.values.forEach { $0.saveNow() }
    }

    // MARK: Helpers

    private func saveRecents() {
        do {
            try recents.save(to: AppPaths.recentsFile)
        } catch {
            Self.log.error("could not save recents: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Can’t open folder"
        alert.informativeText = message
        alert.runModal()
    }
}

// MARK: - Registration

extension View {
    /// Lends this view's `openWindow`/`dismissWindow` to `model` on appear.
    func registeringWindowActions(with model: AppModel) -> some View {
        modifier(WindowActionRegistration(model: model))
    }
}

/// The modifier behind `registeringWindowActions(with:)`.
private struct WindowActionRegistration: ViewModifier {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content.onAppear {
            model.register(openWindow: openWindow, dismissWindow: dismissWindow)
        }
    }
}
