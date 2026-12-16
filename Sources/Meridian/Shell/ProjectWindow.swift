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
        .onAppear {
            LaunchTiming.mark("window")
            if let ref { app.projectWindowAppeared(ref) }
        }
        .onDisappear { if let ref { app.projectWindowDisappeared(ref) } }
    }
}

/// The window's layout (REQUIREMENTS, Window layout; ADR 0007, ADR 0036):
/// the editor column (its tabs in the title bar, then the editor) beside
/// the single side pane on the right, then the status bar. The pane reads
/// as part of the same canvas: the editor's background, a one-point
/// hairline between them (the draggable divider, ADR 0012), and a title
/// row as high as the title bar with the same line under it, so the two
/// lines run across the window as one. The pane's width lives in
/// `ProjectState`, so it comes back on relaunch.
private struct ProjectWorkspace: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    /// The editor keeps at least this much width when the pane grows.
    private static let minEditorWidth: Double = 280

    var body: some View {
        GeometryReader { outer in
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
                            SidePane(project: project, app: app)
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
        .modifier(GitPrompts(git: project.git))
        .background(WindowReader { project.attach($0) })
        // The Plan popup: options, then tofu plan's output (Phase 11), in
        // the status bar popups' look rather than a sheet.
        .onChange(of: project.tofu.isPlanSheetPresented) { _, shown in
            TofuPlanPopup.update(shown: shown, project: project)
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

    /// The editor's tabs (after the traffic lights) with the line under
    /// them drawn by the title bar itself, the configuration banner if any,
    /// and the editor.
    private func editorColumn(systemHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            TitleBar(project: project, app: app, systemHeight: systemHeight)
                // Above the editor, so the search's replace row can hang
                // over it (ADR 0027).
                .zIndex(1)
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

/// The one pane beside the editor, on the right (ADR 0036): its title row,
/// level with the editor's tabs, over the current mode's content (Files,
/// Git or OpenTofu) and, under a one-point line that drags to resize them,
/// the terminal. Either can be hidden, and the other then fills the pane.
private struct SidePane: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    /// Neither half gets shorter than this while both show.
    private static let minHalfHeight: CGFloat = 80

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(project: project, app: app)
                .frame(height: TitleBar.height)
            GeometryReader { geometry in
                let showsMode = project.state.sidebarVisible
                let showsTerminal = project.state.terminalVisible
                VStack(spacing: 0) {
                    if showsMode && showsTerminal {
                        let total = max(0, geometry.size.height - 1)
                        let range = Self.fractionRange(total: total)
                        let terminalHeight = (total * project.state.terminalFraction.clamped(to: range)).rounded()
                        modeContent
                            .frame(height: total - terminalHeight)
                        PaneSplitter(fraction: $project.state.terminalFraction, total: total, range: range)
                        terminal
                            .frame(height: terminalHeight)
                    } else if showsMode {
                        modeContent
                    } else if showsTerminal {
                        terminal
                    }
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

/// The side pane's title row (ADR 0036): as high as the title bar, with
/// the same faint line under it, so the two read as one bar across the
/// window. Its tabs are the views the top of the pane can show, as plain
/// lowercase monospaced names (`files`, then `git` while the Git pane
/// shows, then `tofu` in OpenTofu projects; ADR 0017), the showing one
/// underlined in `PaneStyle.tabHighlight` like the focused editor tab. At
/// the far right is only the panel button that hides the whole pane. The
/// empty space drags the window, like the rest of the title bar.
private struct PaneHeader: View {
    let project: ProjectModel
    let app: AppModel

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some View {
        let shown = project.state.sidebarVisible ? project.state.sidebarMode : nil
        HStack(spacing: 2) {
            PaneTab(mode: .files, isSelected: shown == .files) { project.show(.files) }
            if project.showsGitTab {
                PaneTab(mode: .git, isSelected: shown == .git) { project.show(.git) }
            }
            if project.showsTofuTab {
                PaneTab(mode: .tofu, isSelected: shown == .tofu,
                        detail: project.executionContext.tofuWorkspace) { project.show(.tofu) }
            }
            // Only the empty space drags the window: a drag area under the
            // tabs would take their clicks (`TitleBarBackground`).
            TitleBarBackground(window: project.window)
                .frame(minWidth: 8, maxWidth: .infinity, maxHeight: .infinity)
            ActionButton(MeridianCommands.togglePane, context, iconSize: TitleBar.iconSize)
                .buttonStyle(.borderless)
                .foregroundStyle(TitleBar.iconColor)
        }
        // The first name lines up with the tree's chevrons.
        .padding(.leading, 6)
        .padding(.trailing, TitleBar.controlsPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Behind the tabs, so the showing tab's underline covers its stretch.
        .background(alignment: .bottom) { Hairline(color: PaneStyle.divider) }
        .background(PaneStyle.background)
    }
}

/// A view's tab in the pane's title row: its name in lowercase SF Mono,
/// primary and underlined while it shows, secondary otherwise. Clicking it
/// shows the view; clicking it while it shows does nothing, so the pane
/// never changes under the pointer.
private struct PaneTab: View {
    let mode: ProjectState.SidebarMode
    let isSelected: Bool
    /// Shown after the name in orange: the OpenTofu workspace the window
    /// views through `TF_WORKSPACE` (ADR 0004), since terminals opened
    /// earlier may be on another (ADR 0016).
    var detail: String? = nil
    let select: () -> Void

    private var helpText: String {
        let name = isSelected ? mode.paneTitle : "Show \(mode.paneTitle)"
        guard let detail else { return name }
        return "\(name). Viewing workspace \(detail) in this window (TF_WORKSPACE)."
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 5) {
                Text(mode.rawValue)
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                if let detail {
                    Text("· \(detail)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.orange)
                }
            }
            .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if isSelected {
                    PaneStyle.tabHighlight.frame(height: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(mode.paneTitle)
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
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
