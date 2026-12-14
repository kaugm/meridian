import AppKit
import MeridianCore
import SwiftUI

/// The window for one project folder: it resolves the window's
/// `ProjectRef` to its `ProjectModel`, or explains why there is none (a
/// restored window whose folder was deleted).
struct ProjectWindow: View {
    let ref: ProjectRef?
    let app: AppModel

    var body: some View {
        Group {
            if let ref, ProjectRef.isDirectory(ref.path) {
                ProjectWorkspace(project: app.projectModel(for: ref), app: app)
            } else if let ref {
                ContentUnavailableView(
                    "Folder Not Found",
                    systemImage: "questionmark.folder",
                    description: Text(ref.displayPath)
                )
            } else {
                ContentUnavailableView("No Folder", systemImage: "folder")
            }
        }
        .frame(minWidth: 640, minHeight: 400)
        // Named for the Window menu and Mission Control; the title bar
        // itself shows only the editor's tabs (ADR 0007).
        .navigationTitle(ref?.name ?? "Meridian")
        .onAppear { if let ref { app.projectWindowAppeared(ref) } }
        .onDisappear { if let ref { app.projectWindowDisappeared(ref) } }
    }
}

/// The window's layout (REQUIREMENTS, Window layout; ADR 0007): the editor
/// column beside a single side pane on the right, then the status bar. The
/// title bar is split along the same line: the editor's tabs over the
/// editor, the pane's title over the pane. The pane holds either the
/// current mode's content or the terminal, whichever was chosen last. One
/// flat background throughout, with faint lines under the title bar and
/// between the editor and the pane (the draggable divider, ADR 0012) and a
/// hairline above the status bar. The pane's width lives in `ProjectState`, so it comes back on
/// relaunch.
private struct ProjectWorkspace: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    /// The editor keeps at least this much width when the pane grows.
    private static let minEditorWidth: Double = 280

    var body: some View {
        GeometryReader { outer in
            let titleHeight = TitleBar.height(systemHeight: outer.safeAreaInsets.top)
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    let range = Self.paneRange(total: geometry.size.width)
                    HStack(spacing: 0) {
                        editorColumn(systemHeight: outer.safeAreaInsets.top)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .layoutPriority(1)
                        if project.isSidePaneVisible {
                            PaneSeparator(width: $project.state.paneWidth, range: range,
                                          resizes: .trailing, label: "Side pane divider")
                            SidePane(project: project, app: app, titleHeight: titleHeight)
                                .frame(width: project.state.paneWidth.clamped(to: range))
                        }
                    }
                }
                Hairline()
                StatusBar(project: project, app: app)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(PaneStyle.background)
        .tint(PaneStyle.accent)
        .focusedSceneValue(\.project, project)
        .background(WindowReader { project.attach($0) })
        .onChange(of: project.editor.hasUnsavedChanges, initial: true) { _, dirty in
            // The dot in the close button, as in document apps.
            project.window?.isDocumentEdited = dirty
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may have edited .meridian.toml in another app.
            project.reloadConfig()
            project.git.refresh()
        }
    }

    /// The editor's tabs (after the traffic lights), a faint line under
    /// them (ADR 0012), the configuration banner if any, and the editor.
    private func editorColumn(systemHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            TitleBar(project: project, systemHeight: systemHeight)
            Hairline(color: PaneStyle.divider)
            if !project.configProblems.isEmpty && !project.configBannerDismissed {
                ConfigBanner(project: project)
                Hairline()
            }
            EditorArea(project: project, settings: app.settings)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The widths the side pane may take in a window `total` points wide:
    /// its limits, capped so the editor keeps `minEditorWidth`. The stored
    /// width is left alone, so a pane squeezed by a narrow window grows
    /// back when the window does.
    private static func paneRange(total: Double) -> ClosedRange<Double> {
        let room = max(0, total - minEditorWidth)
        let upper = max(ProjectState.minPaneWidth, min(ProjectState.maxPaneWidth, room))
        return ProjectState.minPaneWidth...upper
    }
}

/// A one-point horizontal line between stacked regions: the separator
/// colour by default, `PaneStyle.divider` under the title bar.
struct Hairline: View {
    var color = PaneStyle.separator

    var body: some View {
        color.frame(height: 1)
    }
}

// MARK: - Side pane

/// The one pane beside the editor, on the right: its title row, level with
/// the editor's tabs in the title bar, over either the current mode's
/// content (Files, Git, Tofu or AWS) or the terminal. Whichever shows fills
/// the pane; the controls that switch between them are in the status bar.
private struct SidePane: View {
    let project: ProjectModel
    let app: AppModel
    /// The title bar's height, which the title row matches.
    let titleHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(project: project, app: app)
                .frame(height: titleHeight)
            Hairline(color: PaneStyle.divider)
            Group {
                if project.state.terminalVisible {
                    TerminalPanel(project: project, app: app)
                } else if project.state.sidebarMode == .files {
                    FilesSidebar(project: project, app: app)
                } else {
                    SidebarModeContent(mode: project.state.sidebarMode, project: project, app: app)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Backgrounds reach into the safe area by default, which here is
            // the title bar: unclipped, the terminal's would cover the title.
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The side pane's title row, which sits in the title bar: the pane's name
/// in bold ("Explorer" for Files), or for the terminal its tab switcher
/// (`TerminalSwitcher`, ADR 0011), centred
/// vertically and aligned left, and its one action at the far right: the file filter's magnifying glass, or New
/// Terminal. The glass expands into the filter field, which takes the
/// whole row while it is open; closing the field (x, Escape, or focus
/// leaving it empty) brings the title back. The empty space between title
/// and action drags the window, like the rest of the title bar.
private struct PaneHeader: View {
    let project: ProjectModel
    let app: AppModel

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some View {
        let terminal = project.state.terminalVisible
        let mode = project.state.sidebarMode
        let filtering = !terminal && mode == .files && project.files.isFilterOpen
        HStack(spacing: 8) {
            if filtering {
                FileFilterField(project: project)
                    .padding(.leading, 8)
            } else {
                if terminal {
                    TerminalSwitcher(project: project, app: app)
                } else {
                    Text(mode.paneTitle)
                        .font(.callout.bold())
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                // Only the empty space drags the window: a drag area under the
                // buttons takes their clicks (`TitleBarBackground`).
                TitleBarBackground(window: project.window)
                    .frame(minWidth: 8, maxWidth: .infinity, maxHeight: .infinity)
                if terminal {
                    action(MeridianCommands.newTerminal)
                } else if mode == .files {
                    action(MeridianCommands.filterFiles)
                }
            }
        }
        // The switcher's wash starts closer to the edge, so its text lines
        // up with the other panes' titles.
        .padding(.leading, filtering ? 0 : terminal ? 10 : 16)
        .padding(.trailing, TitleBar.horizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PaneStyle.background)
    }

    private func action(_ action: MeridianAction) -> some View {
        ActionButton(action, context, iconSize: StatusBar.iconSize)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
    }
}

/// A non-Files mode's content: a placeholder until its phase, or the install
/// hint when its tool is missing. The mode's actions (the same list as its
/// menu-bar menu) are in the pane's context menu, and the AWS pane shows
/// the credential warning: the title bar carries neither (ADR 0006).
private struct SidebarModeContent: View {
    let mode: ProjectState.SidebarMode
    let project: ProjectModel
    let app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if mode == .aws && !app.environmentCredentialNames.isEmpty {
                CredentialWarning(app: app)
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .contextMenu {
            ActionMenuItems(MeridianCommands.actions(for: mode), ActionContext(app: app, project: project))
        }
    }

    @ViewBuilder private var content: some View {
        if let tool = mode.tool {
            Group {
                switch app.tools.status(of: tool) {
                case .unknown:
                    ProgressView().controlSize(.small)
                case .missing:
                    ToolMissingView(tool: tool, app: app)
                case .found:
                    placeholder
                }
            }
            // Looking the tool up is the mode's first use (ARCHITECTURE §1, Laziness).
            .task(id: tool) { await app.tools.check(tool) }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ContentUnavailableView(
            mode.title,
            systemImage: mode.systemImage,
            description: Text("Arrives in Phase \(String(format: "%02d", mode.phase)).")
        )
    }
}

/// Credential variables found in the environment override AWS profiles
/// (ADR 0004). Shown at the top of the AWS pane, and as a dot on its mode
/// icon, so it is never out of sight.
struct CredentialWarning: View {
    let app: AppModel

    static func text(_ app: AppModel) -> String {
        "\(app.environmentCredentialNames.joined(separator: ", ")) set in the environment. "
            + "They override AWS profiles, so Meridian removes them once you choose a profile."
    }

    var body: some View {
        Label(Self.text(app), systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .symbolRenderingMode(.multicolor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
    }
}

// MARK: - Configuration banner

/// A non-modal banner for problems in `.meridian.toml`. The window keeps
/// working with the built-in defaults (or with the valid part, for
/// warnings) while it shows.
private struct ConfigBanner: View {
    let project: ProjectModel

    var body: some View {
        let problems = project.configProblems
        let isError = problems.contains { $0.severity == .error }
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(isError ? "\(ProjectConfig.fileName) has an error and was not applied"
                             : "\(ProjectConfig.fileName) has \(problems.count == 1 ? "a problem" : "problems")")
                    .font(.callout.weight(.semibold))
                ForEach(Array(problems.prefix(3).enumerated()), id: \.offset) { _, problem in
                    Text(problem.description)
                        .font(.callout)
                        .textSelection(.enabled)
                }
                if problems.count > 3 {
                    Text("and \(problems.count - 3) more").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Reveal") {
                NSWorkspace.shared.activateFileViewerSelecting([project.ref.url.appendingPathComponent(ProjectConfig.fileName)])
            }
            Button("Reload") { project.reloadConfig() }
            Button {
                project.configBannerDismissed = true
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isError ? AnyShapeStyle(.orange.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.4)))
    }
}
