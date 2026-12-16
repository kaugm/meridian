import AppKit
import MeridianCore
import SwiftUI

/// The terminal, under the side pane's mode content or filling the pane
/// (ADR 0036): a banner for a stale or finished tab, and the selected tab's
/// terminal, with no header, tab row or scroller. The shell starts right
/// under the line above it, inset 16 points on every side. With more than
/// one tab, a small muted "2/3" in the top right margin opens the tab menu;
/// New Terminal Tab is also in the View menu (Command-T).
struct TerminalPanel: View {
    let project: ProjectModel
    let app: AppModel

    private var terminal: TerminalStore { project.terminal }

    var body: some View {
        VStack(spacing: 0) {
            if let session = terminal.selected {
                if let banner = SessionBanner(session: session, project: project) {
                    banner
                    Hairline()
                }
                TerminalHost(session: session, font: app.settings.terminalFont,
                             wantsFocus: terminal.pendingFocus == session.id) {
                    terminal.pendingFocus = nil
                }
                .id(session.id)
                .overlay(alignment: .topTrailing) {
                    if terminal.sessions.count > 1 {
                        TerminalTabsButton(project: project, app: app)
                    }
                }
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

/// The terminal's tab switcher (ADR 0011, ADR 0036): which tab of how many
/// shows, as "2/3" in small muted SF Mono in the terminal's top right
/// margin, orange when a tab is stale. Clicking it opens a menu of the
/// tabs, with a checkmark on the current one, then Rename Tab, Close Tab
/// and New Terminal Tab, in the status bar popups' look.
struct TerminalTabsButton: View {
    let project: ProjectModel
    let app: AppModel

    @State private var anchor = MenuAnchor()
    @State private var renaming: TerminalSession?
    @State private var newName = ""

    private var terminal: TerminalStore { project.terminal }

    var body: some View {
        if let session = terminal.selected,
           let index = terminal.sessions.firstIndex(where: { $0.id == session.id }) {
            let stale = terminal.sessions.contains(where: isStale)
            Button(action: showMenu) {
                HStack(spacing: 3) {
                    Text("\(index + 1)/\(terminal.sessions.count)")
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
                }
                .font(PaneStyle.chromeFont(size: 10.5))
                .foregroundStyle(stale ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(.tertiary))
                .padding(.horizontal, 6)
                .frame(height: 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(MenuAnchorView(anchor: anchor))
            .padding(.trailing, 4)
            .help(stale ? "Terminal tabs. A tab started with a different AWS profile" : "Terminal tabs")
            .accessibilityLabel("Terminal tab \(index + 1) of \(terminal.sessions.count), \(session.title)")
            .accessibilityHint("Shows the terminal tabs")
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
    }

    /// Whether the tab's shell runs with another AWS profile than the
    /// window's (ADR 0004).
    private func isStale(_ session: TerminalSession) -> Bool {
        session.isRunning && session.startedProfile != project.executionContext.awsProfile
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
}

/// Holds the tab button's AppKit view, which the tab menu pops up from.
@MainActor
private final class MenuAnchor {
    weak var view: NSView?
}

/// An empty view behind the tab button, so the menu can be placed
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

/// Holds one terminal view inset by a 16-point margin on every side (ADR
/// 0036), laid out on every resize. Setting the frame once from the container's bounds doesn't work:
/// the container starts out empty, and insetting an empty rect gives a null
/// one whose infinite origin autoresizing never repairs, so the terminal
/// never showed.
private final class TerminalContainer: NSView {
    private static let margin = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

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
