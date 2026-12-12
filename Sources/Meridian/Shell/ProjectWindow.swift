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
        .navigationTitle(ref?.name ?? "Meridian")
        .navigationSubtitle(ref?.displayPath ?? "")
        .onAppear { if let ref { app.projectWindowAppeared(ref) } }
        .onDisappear { if let ref { app.projectWindowDisappeared(ref) } }
    }
}

/// The window's layout (REQUIREMENTS, Window layout): sidebar with modes,
/// editor area, collapsible bottom panel, and toolbar. Sizes and visibility
/// live in `ProjectState`, so they come back on relaunch.
private struct ProjectWorkspace: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some View {
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            ProjectSidebar(project: project, app: app)
                .navigationSplitViewColumnWidth(min: 180, ideal: project.initialSidebarWidth, max: 480)
        } detail: {
            ProjectDetail(project: project, app: app)
        }
        .toolbar { ProjectToolbar(project: project, app: app) }
        .toolbarTitleMenu {
            ActionMenuItem(MeridianCommands.revealInFinder, context)
            ActionMenuItem(MeridianCommands.copyPath, context)
        }
        .focusedSceneValue(\.project, project)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may have edited .meridian.toml in another app.
            project.reloadConfig()
        }
    }

    /// The split view's column visibility, stored as a Bool per project.
    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { project.state.sidebarVisible ? .all : .detailOnly },
            set: { project.state.sidebarVisible = $0 != .detailOnly }
        )
    }
}

// MARK: - Sidebar

/// The sidebar: a segmented mode switcher (Command-1…4) over the current
/// mode's content.
private struct ProjectSidebar: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar Mode", selection: $project.state.sidebarMode) {
                ForEach(Array(ProjectState.SidebarMode.allCases.enumerated()), id: \.element) { index, mode in
                    Image(systemName: mode.systemImage)
                        .accessibilityLabel(mode.title)
                        .help("\(mode.title) (⌘\(index + 1))")
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            SidebarModeContent(mode: project.state.sidebarMode, app: app)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
            // A collapsed sidebar reports 0; keep the last real width.
            if width > 0 { project.state.sidebarWidth = width.rounded() }
        }
    }
}

/// A mode's content. Placeholders in Phase 01, except that a mode whose tool
/// is missing already shows the install hint.
private struct SidebarModeContent: View {
    let mode: ProjectState.SidebarMode
    let app: AppModel

    var body: some View {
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

// MARK: - Detail

/// The configuration banner, editor area and bottom panel, stacked.
private struct ProjectDetail: View {
    @Bindable var project: ProjectModel
    let app: AppModel

    /// The editor keeps at least this much height when the panel grows.
    private static let minEditorHeight: Double = 120

    var body: some View {
        VStack(spacing: 0) {
            if !project.configProblems.isEmpty && !project.configBannerDismissed {
                ConfigBanner(project: project)
                Divider()
            }
            GeometryReader { geometry in
                let maxPanel = max(ProjectState.minPanelHeight, geometry.size.height - Self.minEditorHeight)
                VStack(spacing: 0) {
                    EditorPlaceholder(settings: app.settings)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if project.state.bottomPanelVisible {
                        PanelDivider(height: $project.state.bottomPanelHeight, range: ProjectState.minPanelHeight...maxPanel)
                        BottomPanel(project: project, app: app)
                            .frame(height: min(max(project.state.bottomPanelHeight, ProjectState.minPanelHeight), maxPanel))
                    }
                }
            }
        }
    }
}

/// Where the editor goes (Phase 03). It already renders in the editor font
/// so Settings › Editor visibly applies live.
private struct EditorPlaceholder: View {
    let settings: AppSettings

    var body: some View {
        VStack(spacing: 12) {
            ContentUnavailableView("No File Open", systemImage: "doc.text",
                                   description: Text("The editor arrives in Phase 03."))
                .fixedSize()
            Text("\(settings.editorFontDisplayName) \(Int(settings.editorFontSize)) pt · tab width \(settings.tabWidth)")
                .font(Font(settings.editorFont))
                .foregroundStyle(.secondary)
        }
    }
}

/// The draggable line above the bottom panel. Dragging up makes the panel
/// taller; the height is saved with the project state.
private struct PanelDivider: View {
    @Binding var height: Double
    let range: ClosedRange<Double>

    @State private var startHeight: Double?

    var body: some View {
        Divider()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = startHeight ?? min(max(height, range.lowerBound), range.upperBound)
                        startHeight = start
                        height = min(max(start - value.translation.height, range.lowerBound), range.upperBound).rounded()
                    }
                    .onEnded { _ in startHeight = nil }
            )
            .padding(.vertical, -3)
            .accessibilityLabel("Bottom panel divider")
    }
}

/// The bottom panel. The embedded terminal arrives in Phase 05; until then
/// it shows what a new terminal would start with, in the terminal font.
private struct BottomPanel: View {
    let project: ProjectModel
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Terminal", systemImage: "apple.terminal")
                    .font(.callout.weight(.medium))
                Spacer()
                ActionButton(MeridianCommands.toggleBottomPanel, ActionContext(app: app, project: project))
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("The terminal arrives in Phase 05. New sessions will start in \(project.ref.displayPath)")
                if let profile = project.executionContext.awsProfile {
                    Text("with AWS_PROFILE=\(profile)")
                }
            }
            .font(Font(app.settings.terminalFont))
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(.background)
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

// MARK: - Toolbar

/// The toolbar (REQUIREMENTS, Window layout): branch, AWS profile and tofu
/// workspace, each a menu of its actions, plus the bottom panel toggle. The
/// project item is the window title's menu. Values are stubs until their
/// phases fill them in.
private struct ProjectToolbar: ToolbarContent {
    let project: ProjectModel
    let app: AppModel

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                ActionMenuItem(MeridianCommands.switchBranch, context)
                ActionMenuItem(MeridianCommands.newBranch, context)
                Divider()
                ActionMenuItem(MeridianCommands.fetch, context)
                ActionMenuItem(MeridianCommands.pull, context)
                ActionMenuItem(MeridianCommands.push, context)
            } label: {
                Label("Branch", systemImage: "arrow.triangle.branch")
            }
            .help("Branch")

            Menu {
                if !app.environmentCredentialNames.isEmpty {
                    Text(credentialWarning)
                    Divider()
                }
                ActionMenuItem(MeridianCommands.switchProfile, context)
                ActionMenuItem(MeridianCommands.verifyIdentity, context)
                ActionMenuItem(MeridianCommands.ssoLogin, context)
            } label: {
                Label(project.executionContext.awsProfile ?? "No Profile",
                      systemImage: app.environmentCredentialNames.isEmpty ? "cloud" : "exclamationmark.triangle")
            }
            .help(app.environmentCredentialNames.isEmpty ? "AWS profile" : credentialWarning)

            Menu {
                ActionMenuItem(MeridianCommands.selectWorkspace, context)
                ActionMenuItem(MeridianCommands.refreshState, context)
            } label: {
                Label(project.state.tofuWorkspace ?? "default", systemImage: "square.stack.3d.up")
            }
            .help("Tofu workspace")
        }
        ToolbarItem(placement: .primaryAction) {
            ActionButton(MeridianCommands.toggleBottomPanel, context)
        }
    }

    /// Explains the credential variables found in the environment (ADR 0004).
    private var credentialWarning: String {
        "\(app.environmentCredentialNames.joined(separator: ", ")) set in the environment. "
            + "They override AWS profiles, so Meridian removes them once you choose a profile."
    }
}
