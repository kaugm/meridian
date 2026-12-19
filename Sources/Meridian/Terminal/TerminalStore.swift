import AppKit
import MeridianCore
import os

/// The terminal tabs at the bottom of one window's side pane.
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

    private(set) var sessions: [TerminalSession] = []
    var selectedID: TerminalSession.ID?
    /// The tab that should get keyboard focus once it is on screen.
    var pendingFocus: TerminalSession.ID?

    /// The window, for sheets.
    @ObservationIgnored weak var window: NSWindow?
    /// Shows the terminal pane; set by `ProjectModel`.
    @ObservationIgnored var showPanel: () -> Void = {}
    /// Whether the side pane, and so the terminal, is on screen; set by
    /// `ProjectModel`.
    @ObservationIgnored var isPanelVisible: () -> Bool = { false }
    /// The window's current scope; set by `ProjectModel`.
    @ObservationIgnored var context: () -> ExecutionContext = { ExecutionContext() }
    @ObservationIgnored private let root: String
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var keyMonitor: Any?

    init(root: String, settings: AppSettings) {
        self.root = root
        self.settings = settings
    }

    var selected: TerminalSession? {
        sessions.first { $0.id == selectedID }
    }

    /// Tabs whose foreground program isn't the shell (vim, tofu apply).
    /// Checks each tab's foreground first: it is asked before closing or
    /// quitting, and must not be stale (the checks are event-driven).
    var busySessions: [TerminalSession] {
        sessions.forEach { $0.updateForeground() }
        return sessions.filter { $0.isRunning && ($0.runningCommand != nil || $0.kind != .shell) }
    }

    // MARK: Opening

    /// A new shell tab in `directory` (the project by default), selected
    /// and, unless `focused` is false, focused. Shows the panel.
    @discardableResult
    func newShell(in directory: String? = nil, focused: Bool = true) -> TerminalSession {
        let folder = directory.flatMap { ProjectRef.isDirectory($0) ? $0 : nil } ?? root
        let context = context()
        let session = TerminalSession(kind: .shell, directory: folder, startedProfile: context.awsProfile)
        add(session, focused: focused)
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

    /// The shell tab `type` would use: the selected tab when it is a shell
    /// at its prompt, else the last such tab; nil when a new tab is needed.
    var idleShell: TerminalSession? {
        func isIdle(_ session: TerminalSession) -> Bool {
            session.kind == .shell && session.isRunning && session.runningCommand == nil
        }
        if let selected, isIdle(selected) { return selected }
        return sessions.last(where: isIdle)
    }

    /// The Power Menu's `$` (ADR 0032): types `line` and Return into
    /// a shell, as if the user had, so it runs with their shell's aliases,
    /// history and environment. The selected tab takes it when it is a
    /// shell at its prompt, else another idle shell tab, else a new one,
    /// which first waits (up to five seconds) for its prompt. Returns
    /// CommandGuard's reason when the line would apply or destroy
    /// infrastructure, and types nothing then (ADR 0029).
    func type(_ line: String) -> String? {
        if let reason = CommandGuard.refusal(shellLine: line) {
            Self.log.error("refused typed command: \(reason, privacy: .public)")
            return reason
        }
        sessions.forEach { $0.updateForeground() }
        let session = idleShell ?? newShell()
        select(session)
        showPanel()
        Task {
            var waited = 0
            while !session.hasIntegration && session.isRunning && waited < 50 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            guard session.isRunning else { return }
            session.send(line + "\r")
        }
        return nil
    }

    // MARK: Foreground checks

    /// Watches key presses while there are tabs, so a tab checks its
    /// foreground program when one may have started or stopped, instead
    /// of on a timer (Phase 13). SwiftTerm hands keys straight to the
    /// process, so an app-local monitor is the place to see them; it only
    /// looks at keys going to one of this window's terminals.
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let view = event.window?.firstResponder as? TerminalSessionView,
                  let session = sessions.first(where: { $0.view === view }) else { return event }
            let keys = event.charactersIgnoringModifiers ?? ""
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            let isControl = event.modifierFlags.contains(.control) && (keys == "c" || keys == "z")
            if isReturn || isControl { session.commandKeySent() }
            return event
        }
    }

    private func stopWatchingKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func add(_ session: TerminalSession, focused: Bool = true) {
        session.view.applyAppearance(font: settings.terminalFont)
        if session.kind == .shell {
            session.onExit = { [weak self] in self?.shellExited($0) }
        }
        sessions.append(session)
        watchKeys()
        selectedID = session.id
        if focused { pendingFocus = session.id }
        showPanel()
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

    /// Closes a tab, ending its process. The terminal always shows (ADR
    /// 0039), so closing the last tab starts a fresh shell in its place;
    /// while the pane is hidden, that waits until it shows again.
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
            stopWatchingKeys()
            if isPanelVisible() { newShell() }
        }
    }

    /// A shell tab's shell ended (`exit`, Control-D). Once the shell reached
    /// a prompt, or it exited cleanly, the user ended it: close the tab as
    /// other terminals do. A shell that failed before its first prompt keeps
    /// its tab, with the exit banner and whatever it printed. So does the
    /// last tab's shell when it never reached a prompt, however it exited:
    /// closing it would start another, which would exit again, forever.
    private func shellExited(_ session: TerminalSession) {
        guard session.hasIntegration || (session.exitStatus == 0 && sessions.count > 1) else { return }
        close(session)
    }

    /// Ends every process; the window is closing. Tabs stay in place (and
    /// the pane's visibility is kept for next time).
    func shutdown() {
        stopWatchingKeys()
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

    /// Names of up to three busy tabs' programs, for alerts.
    static func list(_ sessions: [TerminalSession]) -> String {
        let names = sessions.prefix(3).map { "“\($0.runningCommand ?? $0.title)”" }
        let more = sessions.count > 3 ? " and \(sessions.count - 3) more" : ""
        return names.joined(separator: ", ") + more
    }
}
