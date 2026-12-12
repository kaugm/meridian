import AppKit
import MeridianCore
import SwiftUI

/// App-wide state shared by every window: the open project windows, the
/// recent-projects list, and the bridge from AppKit events to SwiftUI's
/// window actions.
///
/// SwiftUI only hands out `openWindow` and `dismissWindow` inside views, but
/// `mrd` requests and Dock drops arrive at the app delegate. Every scene view
/// therefore registers its actions here (`registeringWindowActions`), and
/// requests that arrive before any view exists wait in `pending`.
@MainActor
@Observable
final class AppModel {
    /// Folders opened recently, newest first.
    private(set) var recents: RecentProjects
    /// Project windows currently on screen.
    private(set) var openProjects: [ProjectRef] = []
    /// The `PATH` of the shell that last ran `mrd`; Phase 01's `Exec` merges
    /// it into the tool search path.
    private(set) var callerPATH: String?

    @ObservationIgnored private var openWindowAction: OpenWindowAction?
    @ObservationIgnored private var dismissWindowAction: DismissWindowAction?
    @ObservationIgnored private var pending: [LaunchRequest] = []

    init() {
        recents = RecentProjects.load(from: AppPaths.recentsFile)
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
    }

    // MARK: Opening projects

    /// Opens the folder in `request`: focuses its window when it is already
    /// open, unless `newWindow` asks for another one.
    func open(_ request: LaunchRequest) {
        guard let openWindow = openWindowAction else {
            pending.append(request)
            return
        }
        if let path = request.callerPATH { callerPATH = path }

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

    /// File › Open Folder…: asks for a folder, then opens it.
    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose a project folder"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.open(path: url.path) }
        }
    }

    /// Shows the welcome window (Dock click with no windows, Window menu).
    func showWelcome() {
        openWindowAction?(id: WindowID.welcome)
    }

    /// File › Open Recent › Clear Menu.
    func clearRecents() {
        recents.clear()
        saveRecents()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    // MARK: Window bookkeeping

    /// A project window appeared: track it and get the welcome window out of the way.
    func projectWindowAppeared(_ ref: ProjectRef) {
        if !openProjects.contains(ref) { openProjects.append(ref) }
        dismissWindowAction?(id: WindowID.welcome)
    }

    /// A project window closed.
    func projectWindowDisappeared(_ ref: ProjectRef) {
        openProjects.removeAll { $0 == ref }
    }

    // MARK: Helpers

    private func saveRecents() {
        try? recents.save(to: AppPaths.recentsFile)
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
