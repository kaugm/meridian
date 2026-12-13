import AppKit
import MeridianCore
import SwiftUI

/// The terminal, filling the side pane under its title row: terminal
/// tabs, a banner for stale or finished tabs, and the selected tab's
/// terminal. New Terminal is in the pane's title row.
struct TerminalPanel: View {
    let project: ProjectModel
    let app: AppModel

    @State private var renaming: TerminalSession?
    @State private var newName = ""

    private var terminal: TerminalStore { project.terminal }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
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

    private var header: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(terminal.sessions) { session in
                        TerminalTab(session: session, isSelected: session.id == terminal.selectedID,
                                    isStale: session.startedProfile != project.executionContext.awsProfile,
                                    select: { terminal.select(session) },
                                    rename: {
                                        newName = session.customTitle ?? ""
                                        renaming = session
                                    },
                                    close: { terminal.requestClose(session) })
                        Divider()
                    }
                }
            }
            // No buttons here: New Terminal is in the pane's title row, and
            // the status bar's terminal toggle (Command-J) hides the pane.
            Spacer(minLength: 0)
        }
        .frame(height: 30)
        .background(PaneStyle.background)
    }
}

/// One terminal tab: an icon, the title (folder or running program), and
/// a close button. Double-click renames.
private struct TerminalTab: View {
    let session: TerminalSession
    let isSelected: Bool
    let isStale: Bool
    let select: () -> Void
    let rename: () -> Void
    let close: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: session.isRunning ? "apple.terminal" : "stop.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(session.title)
                .lineLimit(1)
                .foregroundStyle(session.isRunning && isSelected ? .primary : .secondary)
            if isStale && session.isRunning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help("Started with a different AWS profile")
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.borderless)
            .opacity(hovering || isSelected ? 1 : 0)
            .help("Close Tab")
            .accessibilityLabel("Close \(session.title)")
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(isSelected ? PaneStyle.selectedTab : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: rename)
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(session.directoryDescription)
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
        // The margin around the terminal in the terminal's own background.
        container.wantsLayer = true
        container.layer?.backgroundColor = view.nativeBackgroundColor.cgColor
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
/// resize. Setting the frame once from the container's bounds doesn't work:
/// the container starts out empty, and insetting an empty rect gives a null
/// one whose infinite origin autoresizing never repairs, so the terminal
/// never showed.
private final class TerminalContainer: NSView {
    private static let margin = NSSize(width: 6, height: 4)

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
            x: Self.margin.width, y: Self.margin.height,
            width: max(0, bounds.width - 2 * Self.margin.width),
            height: max(0, bounds.height - 2 * Self.margin.height)
        )
    }
}
