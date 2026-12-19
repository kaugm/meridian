import AppKit
import MeridianAWS
import MeridianCore
import MeridianTofu
import SwiftUI

/// The side pane's OpenTofu mode (Phase 10, ADR 0028), laid out as a page
/// of plain text (ADR 0040): the workspace, the AWS profile, then the
/// state's resources as a tree and its outputs. A banner shows when `tofu
/// init` is needed. Choosing a resource shows it in the editor area
/// (`TofuResourceArea`). The pane's context menu lists the OpenTofu
/// actions (ADR 0017: there is no Tofu menu).
struct TofuPane: View {
    let project: ProjectModel
    let app: AppModel

    private var tofu: TofuStore { project.tofu }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .popupContextMenu {
                StatusMenuSection.sections(for: MeridianCommands.actions(for: .tofu), ActionContext(app: app, project: project))
            }
            .task { await app.tools.check(.tofu) }
    }

    @ViewBuilder private var content: some View {
        switch app.tools.status(of: .tofu) {
        case .unknown:
            ProgressView().controlSize(.small).frame(maxHeight: .infinity)
        case .missing:
            ToolMissingView(tool: .tofu, app: app)
        case .found:
            if !tofu.hasFoundRoots {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            } else if let root = tofu.selectedRoot {
                RootView(project: project, root: root, actions: ActionContext(app: app, project: project))
                    .task(id: tofu.key(for: root)) { await tofu.activate() }
            } else {
                ContentUnavailableView {
                    Label("No Root Modules", systemImage: "cube")
                } description: {
                    Text("No folder here declares a backend, a provider or module calls. "
                         + "List roots in \(ProjectConfig.fileName) under [tofu] roots.")
                }
            }
        }
    }
}

// MARK: - Root

/// One root: its lines, any failure, then the state.
private struct RootView: View {
    let project: ProjectModel
    let root: TofuRoot
    let actions: ActionContext

    private var tofu: TofuStore { project.tofu }

    var body: some View {
        let status = tofu.status(of: root)
        VStack(spacing: 0) {
            WorkspaceLine(project: project, root: root)
            AWSProfileLine(project: project)
            if tofu.roots.count > 1 { RootLine(tofu: tofu, root: root) }
            ChecksLine(tofu: tofu, root: root)
            if let reason = status.initStatus.reason {
                InitBanner(reason: reason) { tofu.confirmInit(root) }
            }
            if let error = tofu.lastError ?? status.workspaceError {
                HStack(alignment: .top) {
                    CommandFailureView(error: error)
                    Spacer(minLength: 0)
                    Button { tofu.lastError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Dismiss")
                }
                .padding(10)
                .background(.red.opacity(0.06))
            }
            Color.clear.frame(height: PaneText.lineHeight)
            StateView(tofu: tofu, root: root, actions: actions)
        }
    }
}

/// `Root: envs/prod ▾`: the root the pane shows, with a menu of the
/// others. Only in a project with more than one.
private struct RootLine: View {
    let tofu: TofuStore
    let root: TofuRoot

    var body: some View {
        PaneField(label: "Root") {
            StatusMenuButton(sections: {
                [StatusMenuSection(items: tofu.roots.map { other in
                    StatusMenuItem(title: other.displayName, isChecked: other.path == root.path, key: other.path) {
                        tofu.select(other)
                    }
                })]
            }, dropsDown: true) {
                HStack(spacing: 6) {
                    Text(root.displayName).lineLimit(1).truncationMode(.head)
                    PaneCaret()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Root module (\(tofu.roots.count) in this project)")
        }
    }
}

/// `Workspace: staging ▾`: the workspace this window's commands use in
/// the root, in orange while viewed through `TF_WORKSPACE` (ADR 0004).
/// Its menu views a workspace, switches the folder's (after an alert),
/// creates and deletes them.
private struct WorkspaceLine: View {
    let project: ProjectModel
    let root: TofuRoot

    private var tofu: TofuStore { project.tofu }

    var body: some View {
        let status = tofu.status(of: root)
        let viewed = tofu.viewed[root.path]
        let names = status.workspaces?.names ?? [status.folderWorkspace]
        PaneField(label: "Workspace") {
            StatusMenuButton(sections: {
                Self.sections(tofu: tofu, root: root, names: names, folder: status.folderWorkspace)
            }, dropsDown: true) {
                HStack(spacing: 6) {
                    Text(tofu.workspace(of: root))
                        .lineLimit(1)
                        .foregroundStyle(viewed == nil ? AnyShapeStyle(PaneStyle.text) : AnyShapeStyle(PaneStyle.orange))
                    if viewed != nil {
                        Text("viewing · folder on \(status.folderWorkspace)")
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    PaneCaret()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(viewed == nil
                  ? "Workspace \(status.folderWorkspace), selected for the folder"
                  : "Viewing \(viewed!) in this window through TF_WORKSPACE; the folder and its terminals stay on \(status.folderWorkspace)")
            if tofu.isBusy { ProgressView().controlSize(.mini) }
        }
    }

    /// The workspace popup: the workspaces to view, the folder's to switch
    /// to and to delete (each under its heading, as the menu's submenus
    /// were), then New and Reload.
    private static func sections(tofu: TofuStore, root: TofuRoot, names: [String],
                                 folder: String) -> [StatusMenuSection] {
        let current = tofu.workspace(of: root)
        var sections = [StatusMenuSection(title: "View in This Window", items: names.map { name in
            StatusMenuItem(title: name, detail: name == folder ? "folder’s workspace" : nil,
                           isChecked: current == name, key: "view:" + name) { tofu.view(name, in: root) }
        })]
        let switchable = names.filter { $0 != folder }
        if !switchable.isEmpty {
            sections.append(StatusMenuSection(title: "Switch Folder’s Workspace", items: switchable.map { name in
                StatusMenuItem(title: "\(name)…", key: "switch:" + name) { tofu.confirmSwitch(to: name, in: root) }
            }))
        }
        let deletable = names.filter { $0 != folder && $0 != TofuWorkspaces.defaultName }
        if !deletable.isEmpty {
            sections.append(StatusMenuSection(title: "Delete Workspace", items: deletable.map { name in
                StatusMenuItem(title: "\(name)…", isDestructive: true, key: "delete:" + name) {
                    tofu.confirmDelete(name, in: root)
                }
            }))
        }
        sections.append(StatusMenuSection(items: [
            StatusMenuItem(title: "New Workspace…") { tofu.promptNewWorkspace(in: root) },
            StatusMenuItem(title: "Reload Workspaces") { Task { await tofu.loadWorkspaces(root) } },
        ]))
        return sections
    }
}

/// `AWS Profile: dev ▾`: the AWS profile this window's commands (tofu among them)
/// run with, and a menu of the profiles in `~/.aws` to switch to. The
/// name is orange while it was chosen for this window rather than coming
/// from `.meridian.toml` or the environment. The menu re-reads the
/// profile files each time it opens.
private struct AWSProfileLine: View {
    let project: ProjectModel

    var body: some View {
        let current = project.awsProfileName
        let chosen = project.state.awsProfile != nil
        PaneField(label: "AWS Profile") {
            StatusMenuButton(sections: { Self.sections(project: project, current: current) },
                             prepare: { await project.aws.loadProfiles() },
                             dropsDown: true) {
                HStack(spacing: 6) {
                    Text(current)
                        .lineLimit(1)
                        .foregroundStyle(chosen ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(PaneStyle.text))
                    PaneCaret()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help(current: current, chosen: chosen))
        }
    }

    private func help(current: String, chosen: Bool) -> String {
        var text = chosen
            ? "AWS profile \(current), chosen for this window: Meridian's commands and new terminal tabs use it"
            : "AWS profile \(current), \(project.config.awsProfile != nil ? "from \(ProjectConfig.fileName)" : "the default")"
        let credentials = AWSStore.environmentCredentialNames
        if project.executionContext.awsProfile == nil, !credentials.isEmpty {
            text += ". \(credentials.joined(separator: ", ")) in Meridian's environment take precedence until you choose a profile"
        }
        return text
    }

    /// The profiles, the current one checked, with their regions; then a
    /// way back to the project's default once one was chosen here.
    private static func sections(project: ProjectModel, current: String) -> [StatusMenuSection] {
        var profiles = project.aws.profiles
        if !profiles.contains(where: { $0.name == current }) {
            profiles.insert(AWSProfile(name: current), at: 0)
        }
        var sections = [StatusMenuSection(title: "AWS Profile", items: profiles.map { profile in
            StatusMenuItem(title: profile.name, detail: profile.region, isChecked: profile.name == current,
                           key: "profile:" + profile.name) { project.selectAWSProfile(profile.name) }
        })]
        if project.aws.profiles.isEmpty {
            sections.append(StatusMenuSection(items: [
                .info("No profiles in ~/.aws/config"),
            ]))
        }
        if project.state.awsProfile != nil {
            let fallback = project.config.awsProfile ?? AWSStore.environmentProfile
            sections.append(StatusMenuSection(items: [
                StatusMenuItem(title: "Use Project Default", detail: fallback, key: "profile-default") {
                    project.selectAWSProfile(nil)
                },
            ]))
        }
        return sections
    }
}

/// The root's last validate and format and the window's plan, when there
/// is any: `✓ Valid` or `2 errors` (opens the Problems popup),
/// `✓ Formatted`, and `Plan +3 ~2 −1` or the running plan's time (opens
/// the plan or its output). Nothing shows before the first of them runs
/// (Phase 11).
private struct ChecksLine: View {
    let tofu: TofuStore
    let root: TofuRoot

    var body: some View {
        let validation = tofu.validations[root.path]
        let isValidating = tofu.validating.contains(root.path)
        let formatted = tofu.formatted[root.path]
        let isFormatting = tofu.formatting.contains(root.path)
        let session = tofu.planSession.flatMap { $0.root == root ? $0 : nil }
        if validation != nil || isValidating || formatted != nil || isFormatting || session != nil {
            HStack(spacing: 12) {
                if isValidating {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Validating…").foregroundStyle(.secondary)
                    }
                } else if let validation {
                    Button { tofu.showProblems() } label: {
                        Label(validation.text, systemImage: validation.errors > 0 ? "xmark.circle.fill"
                              : validation.warnings > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle")
                            .foregroundStyle(validation.errors > 0 ? Color(nsColor: Ayu.error.color)
                                             : validation.warnings > 0 ? Color(nsColor: Ayu.warning.color) : .secondary)
                    }
                    .help("tofu validate, \(validation.date.formatted(.relative(presentation: .named)))")
                }
                if isFormatting {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Formatting…").foregroundStyle(.secondary)
                    }
                } else if let formatted {
                    Label("Formatted", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .help(formatted.help)
                }
                if let session {
                    Button { tofu.showPlanView() } label: { PlanStatus(session: session) }
                        .help(session.isRunning ? "Show tofu plan’s output" : "Show the plan")
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(.plain)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .font(PaneStyle.chromeFont(size: 11))
            .padding(.horizontal, PaneText.inset)
            .frame(height: PaneText.lineHeight)
        }
    }
}

/// `Plan +3 ~2 ±1 −1` in the actions' colours, or where a plan is.
private struct PlanStatus: View {
    let session: TofuPlanSession

    var body: some View {
        HStack(spacing: 5) {
            if case .running(let since) = session.phase {
                ProgressView().controlSize(.mini)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text("Plan running · \(Int(context.date.timeIntervalSince(since)))s").monospacedDigit()
                }
                .foregroundStyle(.secondary)
            } else if let plan = session.plan, session.phase == .ready, !plan.summary.isEmpty {
                Text("Plan").foregroundStyle(.secondary)
                let summary = plan.summary
                ForEach([TofuPlanAction.create, .update, .replace, .delete, .read, .forget].filter { summary[$0] > 0 },
                        id: \.self) { action in
                    Text("\(action.symbol)\(summary[action])").foregroundStyle(TofuPlanStyle.color(for: action))
                }
            } else {
                Text("Plan · \(session.statusText)").foregroundStyle(.secondary)
            }
        }
    }
}

/// `tofu init` is needed: why, and the button that asks to run it.
private struct InitBanner: View {
    let reason: String
    let run: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Run tofu init…", action: run).controlSize(.small)
        }
        .font(.callout)
        .symbolRenderingMode(.multicolor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.orange.opacity(0.1))
    }
}

// MARK: - State

/// The resource tree and outputs, or where the state load is.
private struct StateView: View {
    let tofu: TofuStore
    let root: TofuRoot
    let actions: ActionContext

    var body: some View {
        switch tofu.states[tofu.key(for: root)] {
        case nil:
            ContentUnavailableView {
                Label("State Not Loaded", systemImage: "cube")
            } actions: {
                Button("Load State") { tofu.loadState(root) }
            }
        case .loading(let since):
            VStack(spacing: 10) {
                ProgressView()
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text("Running tofu show -json · \(Int(context.date.timeIntervalSince(since)))s")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Button("Cancel") { tofu.cancelLoad(root) }.controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .needsInit:
            ContentUnavailableView("State Unavailable", systemImage: "cube",
                                   description: Text("Run tofu init first."))
        case .failed(let error):
            if case .cancelled = error {
                ContentUnavailableView {
                    Label("Loading Cancelled", systemImage: "cube")
                } actions: {
                    Button("Load State") { tofu.loadState(root, force: true) }
                }
            } else {
                ScrollView {
                    CommandFailureView(error: error) { tofu.loadState(root, force: true) }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .loaded(let state, let date):
            StateTree(tofu: tofu, root: root, state: state, date: date, expanded: tofu.expandedRows(in: root),
                      detailAddress: tofu.detail.flatMap { $0.root.path == root.path ? $0.resource.address : nil },
                      actions: actions)
        }
    }
}
