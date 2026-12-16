import AppKit
import MeridianCore
import SwiftUI

/// The terminal, filling the side pane under its title row: a banner for
/// a stale or finished tab, and the selected tab's terminal. There is no
/// tab row: the title row's `TerminalSwitcher` picks the tab and has New
/// Terminal beside it (ADR 0011), so the terminal starts right under the
/// title bar.
struct TerminalPanel: View {
    let project: ProjectModel
    let app: AppModel

    private var terminal: TerminalStore { project.terminal }

    var body: some View {
        VStack(spacing: 0) {
            if let session = terminal.selected {
                if let banner = SessionBanner(session: session, project: project) {
                    banner
                    Divider()
                }
                TerminalHost(session: session, font: app.settings.terminalFont,
                             wantsFocus: terminal.pendingFocus == session.id) {
                    terminal.pendingFocus = nil
                }
                .id(session.id)
            } else {
                Color(nsColor: TerminalProfile.current.background)
            }
        }
        .background(PaneStyle.background)
        .onAppear {
            // Showing the pane with no tab starts one.
            if terminal.sessions.isEmpty { terminal.newShell() }
        }
        .onChange(of: app.settings.terminalFont) { _, font in terminal.applyFont(font) }
    }
}

/// The terminal's tab switcher, in the side pane's title row beside the
/// mode's name (ADR 0011, ADR 0015). While the terminal shows it looks like a selected editor tab
/// (icon, title, the same rounded wash) with a chevron, and clicking it
/// opens a menu of the tabs, with a checkmark on the current one, then
/// Rename Tab, Close Tab and New Terminal Tab. With more than one tab a
/// small "2/3" beside it says how many there are. The menu is an `NSMenu`
/// popped up under the label: a SwiftUI `Menu` would draw its label as a
/// pop-up button and drop the tab styling.
struct TerminalSwitcher: View {
    let project: ProjectModel
    let app: AppModel
    /// Whether the terminal fills the pane. While the mode shows instead,
    /// the switcher is plain secondary text with no chevron, and a click
    /// shows the terminal rather than the tab menu (ADR 0015).
    let isSelected: Bool

    @State private var anchor = MenuAnchor()
    @State private var renaming: TerminalSession?
    @State private var newName = ""

    private static let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    private var terminal: TerminalStore { project.terminal }

    var body: some View {
        HStack(spacing: 8) {
            if !isSelected {
                Button { project.showTerminal() } label: { plainLabel }
                    .buttonStyle(.plain)
                    .help("Show Terminal (⌘J)")
            } else if let session = terminal.selected {
                Button(action: showMenu) { label(session) }
                    .buttonStyle(.plain)
                    .background(MenuAnchorView(anchor: anchor))
                    .help(isStale(session) ? "\(session.directoryDescription). Started with a different AWS profile"
                                           : session.directoryDescription)
                    .accessibilityLabel("Terminal tab \(session.title)")
                    .accessibilityHint("Shows the terminal tabs")
                if terminal.sessions.count > 1, let index = terminal.sessions.firstIndex(where: { $0.id == session.id }) {
                    Text("\(index + 1)/\(terminal.sessions.count)")
                        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize - 0.5))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Tab \(index + 1) of \(terminal.sessions.count)")
                }
            } else {
                Text("Terminal")
                    .font(.callout.bold())
                    .padding(.leading, 6)
            }
        }
        .alert("Rename Tab", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                renaming?.customTitle = newName.trimmingCharacters(in: .whitespaces)
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Leave empty to name the tab after its folder or program.")
        }
    }

    /// The unselected look: the current tab's title (or "Terminal") with
    /// the terminal icon, without the wash or chevron.
    private var plainLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: "apple.terminal")
                .font(.caption)
            Text(terminal.selected?.title ?? "Terminal")
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(.secondary)
        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
        .padding(.horizontal, 8)
        .frame(height: TitleBar.itemHeight)
        .contentShape(Self.shape)
    }

    private func label(_ session: TerminalSession) -> some View {
        HStack(spacing: 5) {
            Image(systemName: Self.symbol(for: session, stale: isStale(session)))
                .font(.caption)
                .foregroundStyle(isStale(session) ? Color.orange : Color.secondary)
            Text(session.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(session.isRunning ? .primary : .secondary)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
        .padding(.leading, 8)
        .padding(.trailing, 7)
        .frame(height: TitleBar.itemHeight)
        .background(Self.shape.fill(PaneStyle.selectedTab))
        .contentShape(Self.shape)
    }

    /// Whether the tab's shell runs with another AWS profile than the
    /// window's (ADR 0004).
    private func isStale(_ session: TerminalSession) -> Bool {
        session.isRunning && session.startedProfile != project.executionContext.awsProfile
    }

    /// The tab's icon: a warning when stale, a stop sign once it ended.
    private static func symbol(for session: TerminalSession, stale: Bool) -> String {
        if stale { return "exclamationmark.triangle.fill" }
        return session.isRunning ? "apple.terminal" : "stop.circle"
    }

    // MARK: Menu

    /// Pops up the tab menu under the label, as a status bar style popup.
    private func showMenu() {
        guard let view = anchor.view else { return }
        let selectedID = terminal.selectedID
        let tabs = terminal.sessions.map { session in
            let stale = isStale(session)
            return StatusMenuItem(title: session.title, isChecked: session.id == selectedID,
                                  key: "tab:\(session.id)",
                                  icon: stale ? ("exclamationmark.triangle.fill", PaneStyle.orange) : nil) { [terminal] in
                terminal.select(session)
            }
        }
        var actions: [StatusMenuItem] = []
        if let session = terminal.selected {
            actions.append(StatusMenuItem(title: "Rename Tab…") {
                newName = session.customTitle ?? ""
                renaming = session
            })
            actions.append(StatusMenuItem(title: "Close Tab") { [terminal] in terminal.requestClose(session) })
        }
        let new = MeridianCommands.newTerminal
        let context = ActionContext(app: app, project: project)
        actions.append(StatusMenuItem(title: new.title(context), detail: new.shortcutDescription) { new.perform(context) })
        StatusMenuPopup.toggle(from: view, sections: [StatusMenuSection(items: tabs), StatusMenuSection(items: actions)],
                               dropsDown: true)
    }

    /// A menu item that runs `perform`; the item holds its target, since
    /// `target` is weak.
    private static func item(_ title: String, perform: @escaping @MainActor () -> Void) -> NSMenuItem {
        let target = MenuTarget(perform)
        let item = NSMenuItem(title: title, action: #selector(MenuTarget.invoke), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        return item
    }

    /// SwiftUI's modifiers as AppKit's, to show an action's shortcut.
    private static func modifierFlags(_ modifiers: EventModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return flags
    }
}

/// Holds the switcher label's AppKit view, which the tab menu pops up from.
@MainActor
private final class MenuAnchor {
    weak var view: NSView?
}

/// An empty view behind the switcher label, so the menu can be placed
/// against the label's frame.
private struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}

/// The banner over a tab that is stale (started with another AWS profile;
/// ADR 0004) or whose process has ended.
private struct SessionBanner: View {
    let session: TerminalSession
    let project: ProjectModel
    private let current: String?

    init?(session: TerminalSession, project: ProjectModel) {
        let current = project.executionContext.awsProfile
        guard session.exitStatus != nil || session.startedProfile != current else { return nil }
        self.session = session
        self.project = project
        self.current = current
    }

    var body: some View {
        HStack(spacing: 10) {
            if let status = session.exitStatus {
                Image(systemName: status == 0 ? "checkmark.circle" : "xmark.octagon")
                    .foregroundStyle(status == 0 ? Color.secondary : Color.red)
                Text(session.kind == .shell ? "The shell exited with status \(status)." : "Exited with status \(status).")
                Spacer()
                Button("Close Tab") { project.terminal.close(session) }
                Button("New Terminal") { project.terminal.reopen(session) }
            } else {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Started with \(Self.name(session.startedProfile)).")
                Spacer()
                Button("New Terminal with \(Self.name(current))") { project.terminal.reopen(session) }
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(session.exitStatus == nil ? AnyShapeStyle(.orange.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.4)))
    }

    private static func name(_ profile: String?) -> String {
        profile.map { "AWS profile “\($0)”" } ?? "no AWS profile"
    }
}

/// Puts a session's terminal view on screen. The views belong to the
/// sessions, so hiding the panel or switching tabs keeps the screen.
private struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    let font: NSFont
    let wantsFocus: Bool
    let focused: () -> Void

    func makeNSView(context: Context) -> TerminalContainer {
        TerminalContainer()
    }

    func updateNSView(_ container: TerminalContainer, context: Context) {
        let view = session.view
        container.terminal = view
        if wantsFocus {
            DispatchQueue.main.async {
                view.window?.makeFirstResponder(view)
                focused()
            }
        }
    }
}

/// Holds one terminal view inset by a small margin, laid out on every
/// resize. The leading margin is wider so the first column doesn't sit
/// against the pane's edge. Setting the frame once from the container's bounds doesn't work:
/// the container starts out empty, and insetting an empty rect gives a null
/// one whose infinite origin autoresizing never repairs, so the terminal
/// never showed.
private final class TerminalContainer: NSView {
    private static let margin = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 6)

    // MARK: Background

    /// The margin around the terminal, in the terminal's own background.
    /// Drawn in `updateLayer`, which AppKit calls again when the theme
    /// changes (ADR 0034), so the margin never keeps the old colour.
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("TerminalContainer is created in code only")
    }

    override func updateLayer() {
        layer?.backgroundColor = PaneStyle.backgroundColor.cgColor
    }

    // MARK: Terminal

    /// Weak: the view belongs to its session and may move to a newer container.
    weak var terminal: NSView? {
        didSet {
            guard terminal !== oldValue else { return }
            subviews.forEach { $0.removeFromSuperview() }
            if let terminal {
                terminal.removeFromSuperview()
                terminal.autoresizingMask = []
                addSubview(terminal)
                needsLayout = true
            }
        }
    }

    override func layout() {
        super.layout()
        guard let terminal, terminal.superview === self else { return }
        terminal.frame = NSRect(
            x: Self.margin.left, y: Self.margin.bottom,
            width: max(0, bounds.width - Self.margin.left - Self.margin.right),
            height: max(0, bounds.height - Self.margin.top - Self.margin.bottom)
        )
    }
}
