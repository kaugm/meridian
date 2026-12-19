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
        // itself is empty (ADR 0045).
        .navigationTitle(ref?.name ?? "Meridian")
        .onAppear {
            LaunchTiming.mark("window")
            if let ref { app.projectWindowAppeared(ref) }
        }
        .onDisappear { if let ref { app.projectWindowDisappeared(ref) } }
    }
}

/// The window's layout (REQUIREMENTS, Window layout; ADR 0007, ADR 0037):
/// the empty title bar, the editor's tabs across the whole window (ADR
/// 0045), under them the editor beside the single side pane on the right, then the status
/// bar. The pane reads as part of the same canvas: the editor's background
/// and a one-point hairline between them (the draggable divider, ADR
/// 0012). The pane's width lives in `ProjectState`, so it comes back on
/// relaunch.
private struct ProjectWorkspace: View {
    @Bindable var project: ProjectModel
    let app: AppModel
    @Environment(\.openSettings) private var openSettings

    /// The editor keeps at least this much width when the pane grows.
    private static let minEditorWidth: Double = 280

    var body: some View {
        GeometryReader { outer in
            let range = Self.paneRange(total: outer.size.width)
            let paneWidth = project.state.paneWidth.clamped(to: range)
            VStack(spacing: 0) {
                TitleBar(window: project.window, systemHeight: outer.safeAreaInsets.top)
                TabBar(project: project, app: app)
                HStack(spacing: 0) {
                    editorColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .environment(\.editorInsets, Self.editorInsets(
                            total: outer.size.width, hasSidePane: project.isSidePaneVisible))
                        .layoutPriority(1)
                    if project.isSidePaneVisible {
                        PaneSeparator(width: $project.state.paneWidth, range: range,
                                      resizes: .trailing, label: "Side pane divider")
                        SidePane(project: project, app: app)
                            .frame(width: paneWidth)
                    }
                }
                Hairline(widthFraction: PaneStyle.windowSeparatorFraction)
                StatusBar(project: project, app: app)
            }
            .environment(\.windowEdgeInset, PaneStyle.windowEdgeInset(width: outer.size.width))
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(PaneStyle.background)
        .tint(PaneStyle.accent)
        .focusedSceneValue(\.project, project)
        .modifier(GitPrompts(git: project.git))
        .background(WindowReader { project.attach($0) })
        // The Plan popup: the plan's options (Phase 11), in the status bar
        // popups' look rather than a sheet.
        .onChange(of: project.tofu.isPlanPopupPresented) { _, shown in
            TofuPlanPopup.update(shown: shown, project: project)
        }
        // The Power Menu, in the middle of the window (ADR 0041).
        .onChange(of: project.files.isSearchOpen) { _, shown in
            PowerMenu.update(shown: shown, project: project, app: app) { openSettings() }
        }
        // The commit message, in the same kind of popup (ADR 0040).
        .onChange(of: project.git.isCommitPromptPresented) { _, shown in
            CommitPopup.update(shown: shown, git: project.git)
        }
        .onChange(of: project.editor.hasUnsavedChanges, initial: true) { _, dirty in
            // The dot in the close button, as in document apps.
            project.window?.isDocumentEdited = dirty
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Changes made in other apps reach the window through its
            // FSEvents streams (work tree and git folder) as they happen,
            // so becoming active re-reads nothing: Command-Tab stays free
            // however many windows are open (Phase 13). The config gets a
            // one-stat check, for volumes where FSEvents is unreliable.
            project.reloadConfigIfChanged()
        }
    }

    /// The sides a view filling the editor area keeps clear (ADR 0042).
    private static func editorInsets(total: CGFloat, hasSidePane: Bool) -> EdgeInsets {
        let edge = PaneStyle.windowEdgeInset(width: total)
        return EdgeInsets(top: 0, leading: edge, bottom: 0, trailing: hasSidePane ? PaneStyle.editorPaneGap : edge)
    }

    /// The configuration banner if any, and the editor.
    private var editorColumn: some View {
        VStack(spacing: 0) {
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
/// colour by default, `PaneStyle.divider` under the tab bar. With a
/// `widthFraction` under 1 the line is that share of the width it is given,
/// centred, so it stops short of both edges (ADR 0042).
struct Hairline: View {
    var color = PaneStyle.separator
    var widthFraction: CGFloat = 1

    var body: some View {
        color.frame(height: 1)
            .scaleEffect(x: widthFraction, y: 1)
    }
}

// MARK: - Side pane

/// The one pane beside the editor, on the right (ADR 0036): its title row,
/// just under the tab bar (ADR 0037), over the current view (Explorer,
/// Git or OpenTofu) and, under a one-point line that drags to resize them,
/// the terminal, which always shows while the pane does (ADR 0039).
private struct SidePane: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    /// Neither half gets shorter than this; the terminal's includes its
    /// title row.
    private static let minHalfHeight: CGFloat = 120

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(project: project, app: app)
            GeometryReader { geometry in
                let total = max(0, geometry.size.height - 1)
                let range = Self.fractionRange(total: total)
                let terminalHeight = (total * project.state.terminalFraction.clamped(to: range)).rounded()
                VStack(spacing: 0) {
                    modeContent
                        .frame(height: total - terminalHeight)
                    PaneSplitter(fraction: $project.state.terminalFraction, total: total, range: range)
                    terminal
                        .frame(height: terminalHeight)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The terminal's shares of `total` that leave both halves
    /// `minHalfHeight`, within the saved range.
    private static func fractionRange(total: CGFloat) -> ClosedRange<Double> {
        let limits = ProjectState.terminalFractionRange
        guard total > 2 * minHalfHeight else { return 0.5...0.5 }
        let floor = Double(minHalfHeight / total)
        return max(limits.lowerBound, floor)...min(limits.upperBound, 1 - floor)
    }

    private var modeContent: some View {
        Group {
            switch project.state.sidebarMode {
            case .files: FilesSidebar(project: project, app: app)
            case .git: GitPane(project: project, app: app)
            case .tofu: TofuPane(project: project, app: app)
            }
        }
        .padding(.horizontal, PaneStyle.paneInset)
        .padding(.vertical, PaneStyle.paneVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// The terminal, clipped: backgrounds reach into the safe area by
    /// default, and the terminal's AppKit view would otherwise draw over
    /// its neighbours.
    private var terminal: some View {
        TerminalPanel(project: project, app: app)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }
}

/// The side pane's title row, under the tab bar (ADR 0037): the showing
/// view's name in capitals and a caret. Clicking it opens a menu of the
/// three views right under it, the showing one checked (ADR 0039). Over
/// the Explorer its right end holds the tree's menu button (ADR 0040).
private struct PaneHeader: View {
    let project: ProjectModel
    let app: AppModel

    /// The OpenTofu workspace the window views through `TF_WORKSPACE` (ADR
    /// 0004), shown in orange while that view shows, since terminals opened
    /// earlier may be on another (ADR 0016).
    private var workspace: String? {
        project.state.sidebarMode == .tofu ? project.executionContext.tofuWorkspace : nil
    }

    var body: some View {
        let mode = project.state.sidebarMode
        PaneTitleRow {
            StatusMenuButton(sections: sections, dropsDown: true) {
                HStack(spacing: 6) {
                    Text(mode.paneTitle.uppercased())
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    PaneCaret()
                }
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Switch View")
            .accessibilityLabel("\(mode.paneTitle) view")
            .accessibilityHint("Shows the list of views")
            .accessibilityAddTraits(.isHeader)
            if let workspace {
                Text(workspace)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.orange)
                    .help("Viewing workspace \(workspace) in this window (TF_WORKSPACE).")
            }
            Spacer(minLength: 0)
            if mode == .files {
                ExplorerMenuButton(context: ActionContext(app: app, project: project))
            }
        }
        .popupContextMenu {
            mode == .files ? ExplorerMenu.root(ActionContext(app: app, project: project)) : []
        }
    }

    /// The three views, always all listed; a view that has nothing to show
    /// (no repository, no OpenTofu) says so itself.
    private func sections() -> [StatusMenuSection] {
        [StatusMenuSection(items: ProjectState.SidebarMode.allCases.map { mode in
            StatusMenuItem(title: mode.paneTitle, isChecked: mode == project.state.sidebarMode) {
                project.show(mode)
            }
        })]
    }
}

/// Credential variables found in the environment override AWS profiles
/// (ADR 0004). The status bar's AWS item carries it as an orange dot and
/// its tooltip, so it is never out of sight.
@MainActor enum CredentialWarning {
    static func text(_ app: AppModel) -> String {
        "\(app.environmentCredentialNames.joined(separator: ", ")) set in the environment. "
            + "They override AWS profiles, so Meridian removes them once you choose a profile."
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
