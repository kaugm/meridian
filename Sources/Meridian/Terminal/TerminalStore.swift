import AppKit
import MeridianCore
import os

/// The terminal tabs in one window's bottom panel.
///
/// Each tab runs the user's shell in the project (or a folder from "Open
/// in Terminal Here") with the window's `ExecutionContext` as it was when
/// the tab opened. Processes are never changed afterwards: a profile change
/// marks older tabs stale instead (ADR 0004). Other features run
/// interactive commands (AWS SSO login, git credentials, `tofu init`)
/// through `runInteractive`, which opens a tab and reports the exit status.
@MainActor
@Observable
final class TerminalStore {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "terminal")
    /// How often the foreground program is checked, for tab titles and the
    /// "something is running" question on close.
    private static let pollInterval: Duration = .seconds(1)

    private(set) var sessions: [TerminalSession] = []
    var selectedID: TerminalSession.ID?
    /// The tab that should get keyboard focus once it is on screen.
    var pendingFocus: TerminalSession.ID?

    /// The window, for sheets.
    @ObservationIgnored weak var window: NSWindow?
    /// Shows the terminal pane; set by `ProjectModel`.
    @ObservationIgnored var showPanel: () -> Void = {}
    /// Leaves the terminal once its last tab closes (the pane goes back to
    /// the file tree); set by `ProjectModel`.
    @ObservationIgnored var hidePanel: () -> Void = {}
    /// The window's current scope; set by `ProjectModel`.
    @ObservationIgnored var context: () -> ExecutionContext = { ExecutionContext() }
    @ObservationIgnored private let root: String
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var poll: Task<Void, Never>?

    init(root: String, settings: AppSettings) {
        self.root = root
        self.settings = settings
    }

    var selected: TerminalSession? {
        sessions.first { $0.id == selectedID }
    }

    /// Tabs whose foreground program isn't the shell (vim, tofu apply).
    var busySessions: [TerminalSession] {
        sessions.filter { $0.isRunning && ($0.runningCommand != nil || $0.kind != .shell) }
    }

    // MARK: Opening

    /// A new shell tab in `directory` (the project by default), selected
    /// and focused. Shows the panel.
    @discardableResult
    func newShell(in directory: String? = nil) -> TerminalSession {
        let folder = directory.flatMap { ProjectRef.isDirectory($0) ? $0 : nil } ?? root
        let context = context()
        let session = TerminalSession(kind: .shell, directory: folder, startedProfile: context.awsProfile)
        add(session)
        let shell = ShellLaunch.shell(configured: settings.terminalShell)
        Task {
            do {
                try ShellLaunch.install()
            } catch {
                // The shell still starts, without the directory reports.
            }
            let path = await Exec.shared.searchPath().joined(separator: ":")
            session.start(ShellLaunch.interactiveShell(shell, directory: folder, base: ProcessInfo.processInfo.environment,
                                                       searchPath: path, context: context))
        }
        return session
    }

    /// Runs `command` in a new tab and returns its exit status once it
    /// ends. The tab stays open with the output; the user closes it.
    @discardableResult
    func runInteractive(_ command: [String], context: ExecutionContext? = nil, in directory: String? = nil) async -> Int32 {
        // The same refusal as `Exec`'s: no feature types tofu apply here
        // either (ADR 0029).
        if let reason = CommandGuard.refusal(command: command) {
            Self.log.error("refused interactive command: \(reason, privacy: .public)")
            return 1
        }
        let context = context ?? self.context()
        let folder = directory ?? root
        let session = TerminalSession(kind: .command(command), directory: folder, startedProfile: context.awsProfile)
        add(session)
        let shell = ShellLaunch.shell(configured: settings.terminalShell)
        let path = await Exec.shared.searchPath().joined(separator: ":")
        session.start(ShellLaunch.command(command, shell: shell, directory: folder, base: ProcessInfo.processInfo.environment,
                                          searchPath: path, context: context))
        return await session.waitForExit()
    }

    private func add(_ session: TerminalSession) {
        session.view.applyAppearance(font: settings.terminalFont)
        if session.kind == .shell {
            session.onExit = { [weak self] in self?.shellExited($0) }
        }
        sessions.append(session)
        selectedID = session.id
        pendingFocus = session.id
        showPanel()
        startPolling()
    }

    /// Makes `session` the visible tab, with focus.
    func select(_ session: TerminalSession) {
        selectedID = session.id
        pendingFocus = session.id
    }

    /// The panel is showing: make sure there is a tab, and focus it.
    func focus() {
        if let selected {
            pendingFocus = selected.id
        } else {
            newShell()
        }
    }

    /// Whether keyboard focus is in one of this window's terminals.
    var hasFocus: Bool {
        guard let responder = window?.firstResponder as? TerminalSessionView else { return false }
        return sessions.contains { $0.view === responder }
    }

    /// Window › Show Previous/Next Tab while a terminal has focus.
    func selectAdjacent(_ offset: Int) {
        guard !sessions.isEmpty else { return }
        let index = sessions.firstIndex { $0.id == selectedID } ?? 0
        select(sessions[(index + offset + sessions.count) % sessions.count])
    }

    // MARK: Closing

    /// The tab's ×, and Command-W in the terminal: asks first when a
    /// program is running in it.
    func requestClose(_ session: TerminalSession) {
        guard session.isRunning, session.runningCommand != nil || session.kind != .shell else {
            close(session)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Terminate “\(session.runningCommand ?? session.title)”?"
        alert.informativeText = "Closing the tab ends the process running in it."
        alert.addButton(withTitle: "Terminate")
        alert.addButton(withTitle: "Cancel")
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .alertFirstButtonReturn { self?.close(session) }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handler) } else { handler(alert.runModal()) }
    }

    /// Closes a tab, ending its process. Closing the last tab leaves the
    /// terminal for the file tree, so an empty pane is never left on screen; showing it again
    /// opens a fresh shell (`focus()`).
    func close(_ session: TerminalSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        session.onExit = nil
        session.terminate()
        session.view.removeFromSuperview()
        sessions.remove(at: index)
        if selectedID == session.id {
            selectedID = sessions.isEmpty ? nil : sessions[min(index, sessions.count - 1)].id
        }
        if sessions.isEmpty {
            poll?.cancel()
            poll = nil
            hidePanel()
        }
    }

    /// A shell tab's shell ended (`exit`, Control-D). Once the shell reached
    /// a prompt, or it exited cleanly, the user ended it: close the tab as
    /// other terminals do. A shell that failed before its first prompt keeps
    /// its tab, with the exit banner and whatever it printed.
    private func shellExited(_ session: TerminalSession) {
        guard session.hasIntegration || session.exitStatus == 0 else { return }
        close(session)
    }

    /// Ends every process; the window is closing. Tabs stay in place (and
    /// the pane's visibility is kept for next time).
    func shutdown() {
        poll?.cancel()
        sessions.forEach {
            $0.onExit = nil
            $0.terminate()
        }
    }

    /// "Started with <profile>. New Terminal with <profile>": replaces a
    /// stale tab with a fresh one in its directory.
    func reopen(_ session: TerminalSession) {
        let fresh = newShell(in: session.directory)
        if let index = sessions.firstIndex(where: { $0.id == session.id }),
           let new = sessions.firstIndex(where: { $0.id == fresh.id }) {
            sessions.swapAt(index, new)
        }
        if !session.isRunning || session.runningCommand == nil { close(session) }
    }

    // MARK: Appearance

    /// Settings › Terminal font, applied to every tab.
    func applyFont(_ font: NSFont) {
        for session in sessions where session.view.font != font {
            session.view.applyAppearance(font: font)
        }
    }

    // MARK: Polling

    private func startPolling() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: TerminalStore.pollInterval)
                self?.sessions.forEach { $0.updateForeground() }
            }
        }
    }

    /// Names of up to three busy tabs' programs, for alerts.
    static func list(_ sessions: [TerminalSession]) -> String {
        let names = sessions.prefix(3).map { "“\($0.runningCommand ?? $0.title)”" }
        let more = sessions.count > 3 ? " and \(sessions.count - 3) more" : ""
        return names.joined(separator: ", ") + more
    }
}
