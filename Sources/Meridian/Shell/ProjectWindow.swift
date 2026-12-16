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

/// The window's layout (REQUIREMENTS, Window layout; ADR 0007, ADR 0035):
/// the title bar with the editor's tabs across the whole window, the
/// editor below it, and the single side pane floating over the editor's
/// right side as a rounded card, then the status bar. The pane holds
/// either the current mode's content or the terminal, whichever was chosen
/// last. One flat background throughout, with a faint line under the tabs
/// and a hairline above the status bar; the card's left edge is the
/// draggable divider (ADR 0012). The pane's width lives in `ProjectState`,
/// so it comes back on relaunch.
private struct ProjectWorkspace: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    /// The editor keeps at least this much width when the pane grows.
    private static let minEditorWidth: Double = 280
    /// The gap between the floating pane card and the editor's edges.
    private static let cardInset: CGFloat = 8
    /// The height of the card's title row: shorter than the title bar,
    /// since the row no longer sits in it.
    private static let cardHeaderHeight: CGFloat = 40
    private static let cardShape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        GeometryReader { outer in
            VStack(spacing: 0) {
                editorColumn(systemHeight: outer.safeAreaInsets.top)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    /// and the editor with the side pane card floating over it.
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
            GeometryReader { geometry in
                EditorArea(project: project, settings: app.settings)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .trailing) {
                        if project.isSidePaneVisible {
                            paneCard(range: Self.paneRange(total: geometry.size.width - 2 * Self.cardInset))
                        }
                    }
            }
        }
    }

    /// The side pane as a card floating over the editor (ADR 0035): the
    /// flat background in a rounded shape with a faint border and a soft
    /// shadow, inset from the editor's edges. Its left edge takes drags to
    /// resize it, as the divider did.
    private func paneCard(range: ClosedRange<Double>) -> some View {
        SidePane(project: project, app: app, titleHeight: Self.cardHeaderHeight)
            .frame(width: project.state.paneWidth.clamped(to: range))
            // The content is clipped to the card, the terminal's AppKit view
            // included; the shadow is drawn by the shape behind it.
            .clipShape(Self.cardShape)
            .background {
                Self.cardShape
                    .fill(PaneStyle.background)
                    .shadow(color: .black.opacity(0.14), radius: 14, x: 0, y: 4)
            }
            .overlay { Self.cardShape.strokeBorder(PaneStyle.divider, lineWidth: 1) }
            .overlay(alignment: .leading) {
                PaneSeparator(width: $project.state.paneWidth, range: range,
                              resizes: .trailing, label: "Side pane divider", color: .clear)
            }
            .padding(Self.cardInset)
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

/// The one pane, floating over the editor's right side as a card: its
/// title row over either the current mode's content (Files, Git or
/// OpenTofu) or the terminal. Whichever shows fills
/// the pane; the title row switches between them (ADR 0015).
private struct SidePane: View {
    let project: ProjectModel
    let app: AppModel
    /// The title bar's height, which the title row matches.
    let titleHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            // No line under the title row (ADR 0014).
            PaneHeader(project: project, app: app)
                .frame(height: titleHeight)
            Group {
                if project.state.terminalVisible {
                    TerminalPanel(project: project, app: app)
                } else if project.state.sidebarMode == .files {
                    FilesSidebar(project: project, app: app)
                } else if project.state.sidebarMode == .git {
                    GitPane(project: project, app: app)
                } else if project.state.sidebarMode == .tofu {
                    TofuPane(project: project, app: app)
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

/// The side pane's title row, at the top of the card, which switches
/// what the pane shows (ADR 0015, ADR 0016, ADR 0017): always the
/// Explorer first, then Source Control while the Git pane shows, then in
/// OpenTofu projects an OpenTofu tab, then the terminal's tab switcher.
/// The one showing sits on the selected-tab wash, like the editor's tabs.
/// Clicking another one switches to it; clicking the terminal's while it
/// shows opens its tab menu (ADR 0011). At the far right is only the panel
/// button that hides the whole pane: New File, New Folder and New Terminal
/// Tab are in the File and View menus, the tree's context menu and the
/// terminal's tab menu.
private struct PaneHeader: View {
    let project: ProjectModel
    let app: AppModel

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some View {
        let terminal = project.state.terminalVisible
        let mode = project.state.sidebarMode
        HStack(spacing: 4) {
            ModeChip(mode: .files, isSelected: !terminal && mode == .files) { project.show(.files) }
                .layoutPriority(1)
            if project.showsGitTab {
                ModeChip(mode: .git, isSelected: !terminal && mode == .git) { project.show(.git) }
                    .layoutPriority(1)
            }
            if project.showsTofuTab {
                ModeChip(mode: .tofu, isSelected: !terminal && mode == .tofu,
                         detail: project.executionContext.tofuWorkspace) { project.show(.tofu) }
                    .layoutPriority(1)
            }
            TerminalSwitcher(project: project, app: app, isSelected: terminal)
                .layoutPriority(2)
            Spacer(minLength: 8)
            ActionButton(MeridianCommands.togglePane, context, iconSize: TitleBar.iconSize)
                .buttonStyle(.borderless)
                .foregroundStyle(TitleBar.iconColor)
        }
        // The washes start closer to the edge, so their text lines up with
        // the tree's rows.
        .padding(.leading, 8)
        .padding(.trailing, TitleBar.controlsPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PaneStyle.background)
    }
}

/// A mode's tab in the pane's title row: its icon and pane name, on the
/// selected-tab wash while the mode shows, plain secondary text while
/// something else does. Clicking it shows the mode; clicking it while it
/// shows does nothing, so the pane never hides under the pointer.
private struct ModeChip: View {
    let mode: ProjectState.SidebarMode
    let isSelected: Bool
    /// Shown after the name in orange: the OpenTofu workspace the window
    /// views through `TF_WORKSPACE` (ADR 0004), since terminals opened
    /// earlier may be on another. It was the status bar's Tofu item until
    /// ADR 0016.
    var detail: String? = nil
    let select: () -> Void

    private static let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    private static let iconSize: CGFloat = 12.5

    private var helpText: String {
        let name = isSelected ? mode.paneTitle : "Show \(mode.paneTitle)"
        guard let detail else { return name }
        return "\(name). Viewing workspace \(detail) in this window (TF_WORKSPACE)."
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 5) {
                Group {
                    if let glyph = mode.glyph {
                        glyph.icon(size: Self.iconSize)
                    } else {
                        Image(systemName: mode.systemImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: Self.iconSize, height: Self.iconSize)
                    }
                }
                .foregroundStyle(.secondary)
                Text(mode.paneTitle)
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
            .frame(height: TitleBar.itemHeight)
            .background(Self.shape.fill(isSelected ? PaneStyle.selectedTab : .clear))
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
    }
}

/// A non-Files mode's content: a placeholder until its phase, or the install
/// hint when its tool is missing. The mode's actions are in the pane's
/// context menu, the one place they are listed since the menu bar lost its
/// Git and Tofu menus (ADR 0017).
private struct SidebarModeContent: View {
    let mode: ProjectState.SidebarMode
    let project: ProjectModel
    let app: AppModel

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        .popupContextMenu {
            StatusMenuSection.sections(for: MeridianCommands.actions(for: mode), ActionContext(app: app, project: project))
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
