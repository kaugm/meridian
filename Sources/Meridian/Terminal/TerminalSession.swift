import AppKit
import Darwin
import MeridianCore
import os
import SwiftTerm

/// One terminal tab: its SwiftTerm view, the process running in it, and
/// what the tab strip shows about it.
///
/// Ported from vtx's `TerminalPane`, without the split-tree `Pane` base
/// (no splits in the panel). Like an editor `Buffer`, the session owns its
/// view for as long as the tab is open, so switching tabs or hiding the
/// panel keeps the screen and scrollback.
@MainActor
@Observable
final class TerminalSession: Identifiable {
    /// What the tab was started for.
    enum Kind: Equatable {
        /// The user's shell, with integration.
        case shell
        /// One command from `TerminalStore.runInteractive`.
        case command([String])
    }

    let id = UUID()
    let kind: Kind
    /// The AWS profile the process started with. Processes keep the
    /// environment they started with, so a later profile change makes the
    /// tab stale (ADR 0004).
    let startedProfile: String?
    /// The working directory from the shell's OSC 7 reports.
    private(set) var directory: String
    /// The foreground program when it isn't the shell itself (vim, tofu).
    private(set) var runningCommand: String?
    /// Set when the process ended; nil while it runs. A signal is reported
    /// as 128 + its number, as shells do.
    private(set) var exitStatus: Int32?
    /// The shell has reported its directory at least once: integration
    /// works, and the first prompt is up.
    private(set) var hasIntegration = false
    /// A name the user gave the tab (double-click the tab).
    var customTitle: String?

    @ObservationIgnored let view: TerminalSessionView
    @ObservationIgnored private var delegateProxy: DelegateProxy?
    @ObservationIgnored private var exitWaiters: [CheckedContinuation<Int32, Never>] = []
    /// The pending foreground checks after the user's last Return.
    @ObservationIgnored private var foregroundCheck: Task<Void, Never>?
    /// Called once when the process ends; `TerminalStore` uses it to close
    /// shell tabs the user exited.
    @ObservationIgnored var onExit: ((TerminalSession) -> Void)?

    init(kind: Kind, directory: String, startedProfile: String?) {
        self.kind = kind
        self.directory = directory
        self.startedProfile = startedProfile
        view = TerminalSessionView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        let proxy = DelegateProxy(session: self)
        delegateProxy = proxy
        view.processDelegate = proxy
        view.onCommandKey = { [weak self] in self?.commandKeySent() }
        view.optionAsMetaKey = true
        view.changeScrollback(10_000)
    }

    // MARK: Title

    /// What the tab strip shows: the user's name for the tab, else the
    /// running program, else the directory (or the command for a
    /// `runInteractive` tab).
    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if case .command(let arguments) = kind { return arguments.joined(separator: " ") }
        if let runningCommand { return runningCommand }
        let home = NSHomeDirectory()
        if directory == home { return "~" }
        return (directory as NSString).lastPathComponent
    }

    /// The full directory for the tooltip, with `~` for home.
    var directoryDescription: String { ProjectRef.abbreviate(directory) }

    var isRunning: Bool { exitStatus == nil }

    // MARK: Process

    /// Starts the process described by `launch`.
    func start(_ launch: ShellLaunch.Launch) {
        view.startProcess(executable: launch.executable, args: launch.arguments,
                          environment: launch.environmentList, execName: launch.execName,
                          currentDirectory: directory)
        updateForeground()
    }

    /// Waits for the process to end and returns its exit status.
    func waitForExit() async -> Int32 {
        if let exitStatus { return exitStatus }
        return await withCheckedContinuation { exitWaiters.append($0) }
    }

    /// Ends the process (the tab or window is closing).
    func terminate() {
        foregroundCheck?.cancel()
        guard isRunning else { return }
        view.terminate()
    }

    /// Types `text` into the terminal as if the user had (the command
    /// palette's `$`), then checks the foreground as a Return key would.
    func send(_ text: String) {
        view.send(txt: text)
        commandKeySent()
    }

    // MARK: Foreground program

    /// The user pressed Return, Control-C or Control-Z, or pasted: a program may be
    /// starting or stopping. Checks the foreground a moment later, and
    /// again once slow starts (a shell alias, `exec`) have settled. This
    /// replaces a once-a-second poll, so an idle terminal never wakes
    /// the app (Phase 13); the prompt's OSC 7 report covers the program
    /// ending, and closing or quitting checks again before it asks.
    func commandKeySent() {
        foregroundCheck?.cancel()
        foregroundCheck = Task { [weak self] in
            for delay in [Duration.milliseconds(120), .seconds(1)] {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.updateForeground()
            }
        }
    }

    /// Checks which program is in the foreground of the terminal: the
    /// process group that owns the pty, when it isn't the shell's. Two
    /// cheap system calls; run on events, never on a timer.
    func updateForeground() {
        guard isRunning else {
            if runningCommand != nil { runningCommand = nil }
            return
        }
        let shell = view.process.shellPid
        let group = tcgetpgrp(view.process.childfd)
        var name: String?
        if group > 0, group != shell {
            var buffer = [CChar](repeating: 0, count: 256)
            if proc_name(group, &buffer, UInt32(buffer.count)) > 0 {
                name = String(cChars: buffer)
            }
        }
        if name != runningCommand { runningCommand = name }
    }

    // MARK: Process events

    fileprivate func directoryReported(_ report: String) {
        if !hasIntegration { hasIntegration = true }
        // Reported at every prompt: whatever ran has finished.
        updateForeground()
        guard let path = ShellLaunch.directory(fromReport: report, localHost: Self.localHost) else { return }
        if path != directory { directory = path }
    }

    fileprivate func processEnded(_ code: Int32?) {
        guard exitStatus == nil else { return }
        exitStatus = code ?? 128 + SIGHUP
        runningCommand = nil
        foregroundCheck?.cancel()
        let waiters = exitWaiters
        exitWaiters = []
        waiters.forEach { $0.resume(returning: exitStatus ?? 0) }
        onExit?(self)
    }

    private static let localHost: String = {
        var buffer = [CChar](repeating: 0, count: 256)
        gethostname(&buffer, buffer.count)
        return String(cChars: buffer)
    }()

    /// Receives SwiftTerm's callbacks, which may come from other threads,
    /// and hands them to the session on the main actor.
    private final class DelegateProxy: NSObject, LocalProcessTerminalViewDelegate, @unchecked Sendable {
        // Only read on the main actor.
        nonisolated(unsafe) weak var session: TerminalSession?

        init(session: TerminalSession) {
            self.session = session
        }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
            guard let directory else { return }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.session?.directoryReported(directory) }
            }
        }

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.session?.processEnded(exitCode) }
            }
        }
    }
}

/// The terminal view itself: SwiftTerm's `LocalProcessTerminalView` with
/// the Mac touches from vtx: a small context menu, Control-click, Command-K
/// to clear, and colors that follow light and dark mode.
final class TerminalSessionView: LocalProcessTerminalView {
    /// Called when the user presses a key that can start or stop a
    /// program (Return, Control-C, Control-Z; `TerminalStore` watches the
    /// keys) or pastes.
    var onCommandKey: (() -> Void)?

    // MARK: Input

    /// A paste can hold whole command lines.
    override func paste(_ sender: Any) {
        super.paste(sender)
        onCommandKey?()
    }

    // MARK: Appearance

    /// Applies Terminal.app's colors, resolved for the current appearance,
    /// and the font from Settings › Terminal.
    func applyAppearance(font: NSFont) {
        let profile = TerminalProfile.current
        let appearance = effectiveAppearance
        if self.font != font { self.font = font }
        nativeBackgroundColor = profile.background.resolved(for: appearance)
        nativeForegroundColor = profile.foreground.resolved(for: appearance)
        caretColor = profile.cursor.resolved(for: appearance)
        selectedTextBackgroundColor = profile.selection.resolved(for: appearance)
        setCursorStyle(profile.cursorStyle)
        installColors(profile.ansi.map { $0.resolved(for: appearance).terminalColor })
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance(font: font)
    }

    // MARK: Scroller

    /// The terminal shows no scroller, not even the overlay one that
    /// flashes while scrolling (ADR 0036): SwiftTerm has no setting for
    /// that, so its scroller and overlay knob are taken out as it adds
    /// them (again whenever it re-stacks its views). Scrolling with the
    /// trackpad or wheel still works; it never went through the scroller.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard subview is NSScroller || String(describing: type(of: subview)).hasSuffix("ScrollerIndicator") else { return }
        // Not while AppKit is still adding it.
        DispatchQueue.main.async { [weak subview, weak self] in
            guard let subview, subview.superview === self else { return }
            subview.removeFromSuperview()
        }
    }

    // MARK: Screens

    /// True while a full-screen program (vim, less, htop) owns the
    /// alternate screen. SwiftTerm reports switches from its parser thread.
    var isAlternateScreen: Bool { alternate.withLock { $0 } }
    private let alternate = OSAllocatedUnfairLock(initialState: false)

    override func bufferActivated(source: Terminal) {
        let isAlternate = source.isCurrentBufferAlternate
        alternate.withLock { $0 = isAlternate }
        super.bufferActivated(source: source)
    }

    // MARK: Clearing

    /// View › Clear Terminal (Command-K), as in Terminal.app: clears the
    /// screen and scrollback, and the shell redraws its prompt. In a
    /// full-screen program only the scrollback goes.
    @objc func clearScrollback(_ sender: Any?) {
        feed(text: "\u{1b}[3J")
        if !isAlternateScreen {
            send(data: [0x0c])   // ^L
        }
    }

    // MARK: Menu

    /// The terminal's right-click menu, shown as a popup by `ContextMenus`;
    /// none while a program tracks the mouse, so the click reaches it.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard currentMouseMode == .off else { return nil }
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        menu.automaticallyInsertsWritingToolsItems = false
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        let clear = menu.addItem(withTitle: "Clear Terminal", action: #selector(clearScrollback(_:)), keyEquivalent: "k")
        clear.target = self
        return menu
    }

    /// macOS adds AutoFill to the context menu of any text-input view;
    /// this removes it (and Writing Tools) by title, as vtx does.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        for item in menu.items.reversed() {
            let title = item.title.lowercased()
            if ["autofill", "auto fill", "writing tools"].contains(where: title.contains) {
                menu.removeItem(item)
            }
        }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
    }

    /// Any click focuses the terminal, even when a program takes the
    /// click. (Control-click opens the menu through `ContextMenus` before
    /// it gets here.)
    override func mouseDown(with event: NSEvent) {
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        super.mouseDown(with: event)
    }
}

extension String {
    /// A NUL-terminated C buffer as a string.
    init(cChars buffer: [CChar]) {
        self.init(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
