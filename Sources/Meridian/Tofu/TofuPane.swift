import AppKit
import MeridianAWS
import MeridianCore
import MeridianTofu
import SwiftUI

/// The side pane's OpenTofu mode (Phase 10, ADR 0028): the root and its
/// workspace at the top, a banner when `tofu init` is needed, the state's
/// filter, and the state tree (modules › resources). Choosing a resource
/// shows it in the editor area (`TofuResourceArea`). The pane's context
/// menu lists the OpenTofu actions (ADR 0017: there is no Tofu menu).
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
            if tofu.roots.count > 1 { RootLine(tofu: tofu, root: root) }
            WorkspaceLine(project: project, root: root)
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
            Hairline(color: PaneStyle.divider)
            StateView(tofu: tofu, root: root, actions: actions)
        }
    }
}

/// The root the pane shows, with a menu of the others.
private struct RootLine: View {
    let tofu: TofuStore
    let root: TofuRoot

    var body: some View {
        StatusMenuButton(sections: {
            [StatusMenuSection(items: tofu.roots.map { other in
                StatusMenuItem(title: other.displayName, isChecked: other.path == root.path, key: other.path) {
                    tofu.select(other)
                }
            })]
        }, dropsDown: true) {
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(root.displayName).lineLimit(1).truncationMode(.head)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 12)
        .frame(height: 26)
        .help("Root module (\(tofu.roots.count) in this project)")
    }
}

/// `◇ staging   ☁ dev`: the workspace this window's commands use in the
/// root, in orange while viewed through `TF_WORKSPACE` (ADR 0004), then
/// the AWS profile they use. The workspace's menu views a workspace,
/// switches the folder's (after an alert), creates and deletes them; the
/// profile's switches the window's profile (`AWSProfileButton`).
private struct WorkspaceLine: View {
    let project: ProjectModel
    let root: TofuRoot

    private var tofu: TofuStore { project.tofu }

    var body: some View {
        let status = tofu.status(of: root)
        let viewed = tofu.viewed[root.path]
        let names = status.workspaces?.names ?? [status.folderWorkspace]
        HStack(spacing: 6) {
            StatusMenuButton(sections: {
                Self.sections(tofu: tofu, root: root, names: names, folder: status.folderWorkspace)
            }, dropsDown: true) {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary)
                    Text(tofu.workspace(of: root))
                        .lineLimit(1)
                        .foregroundStyle(viewed == nil ? AnyShapeStyle(PaneStyle.text) : AnyShapeStyle(PaneStyle.orange))
                    if viewed != nil {
                        Text("viewing · folder on \(status.folderWorkspace)")
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(viewed == nil
                  ? "Workspace \(status.folderWorkspace), selected for the folder"
                  : "Viewing \(viewed!) in this window through TF_WORKSPACE; the folder and its terminals stay on \(status.folderWorkspace)")
            AWSProfileButton(project: project)
                .padding(.leading, 8)
            Spacer(minLength: 0)
            if tofu.isBusy { ProgressView().controlSize(.mini) }
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 12)
        .frame(height: 26)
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

/// `☁ dev ⌄`: the AWS profile this window's commands (tofu among them)
/// run with, and a menu of the profiles in `~/.aws` to switch to. The
/// name is orange while it was chosen for this window rather than coming
/// from `.meridian.toml` or the environment. The menu re-reads the
/// profile files each time it opens.
private struct AWSProfileButton: View {
    let project: ProjectModel

    var body: some View {
        let current = project.awsProfileName
        let chosen = project.state.awsProfile != nil
        StatusMenuButton(sections: { Self.sections(project: project, current: current) },
                         prepare: { await project.aws.loadProfiles() },
                         dropsDown: true) {
            HStack(spacing: 6) {
                Image(systemName: "cloud").foregroundStyle(.secondary)
                Text(current)
                    .lineLimit(1)
                    .foregroundStyle(chosen ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(PaneStyle.text))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(help(current: current, chosen: chosen))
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

/// The root's last validate and the window's plan, when there is either:
/// `✓ Valid` or `2 errors` (opens the Problems popup), and `Plan +3 ~2 −1`
/// or the running plan's time (opens the plan or its sheet). Nothing shows
/// before the first of them runs (Phase 11).
private struct ChecksLine: View {
    let tofu: TofuStore
    let root: TofuRoot

    var body: some View {
        let validation = tofu.validations[root.path]
        let isValidating = tofu.validating.contains(root.path)
        let session = tofu.planSession.flatMap { $0.root == root && $0.phase != .configuring ? $0 : nil }
        if validation != nil || isValidating || session != nil {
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
                if let session {
                    Button { tofu.showPlanSession() } label: { PlanStatus(session: session) }
                        .help(session.isRunning ? "Show tofu plan’s output" : "Show the plan")
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(.plain)
            .labelStyle(.titleAndIcon)
            .font(PaneStyle.chromeFont(size: 11))
            .padding(.horizontal, 12)
            .frame(height: 22)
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

/// The filter and the tree, or where the state load is.
private struct StateView: View {
    @Bindable var tofu: TofuStore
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
            loaded(state, at: date)
        }
    }

    @ViewBuilder private func loaded(_ state: TofuState, at date: Date) -> some View {
        if state.isEmpty {
            ContentUnavailableView {
                Label("Empty State", systemImage: "cube")
            } description: {
                Text("The “\(tofu.workspace(of: root))” workspace tracks no resources.")
            } actions: {
                Button("Reload State") { tofu.loadState(root, force: true) }
            }
        } else {
            VStack(spacing: 0) {
                FilterField(tofu: tofu)
                Hairline(color: PaneStyle.divider)
                if tofu.filterMatches?.isEmpty == true {
                    ContentUnavailableView.search(text: tofu.filter)
                } else {
                    StateOutline(tofu: tofu, root: root, state: state, matches: tofu.filterMatches,
                                 actions: actions, revision: tofu.treeRevision)
                }
                Hairline(color: PaneStyle.divider)
                Footer(state: state, date: date, actions: actions)
            }
        }
    }
}

/// The state's filter: address, type, or `attr=value`.
private struct FilterField: View {
    @Bindable var tofu: TofuStore

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
            TextField("Filter: address, type or attr=value", text: $tofu.filter)
                .textFieldStyle(.plain)
                .onKeyPress(.escape) {
                    tofu.filter = ""
                    return .handled
                }
            if tofu.isFiltering {
                ProgressView().controlSize(.mini)
            } else if let matches = tofu.filterMatches {
                Text("\(matches.count)").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 12)
        .frame(height: 28)
    }
}

/// How many resources, where they came from and when, and Reload State.
private struct Footer: View {
    let state: TofuState
    let date: Date
    let actions: ActionContext

    var body: some View {
        HStack(spacing: 6) {
            Text("\(state.resources.count.formatted()) \(state.resources.count == 1 ? "resource" : "resources")")
            if state.source == .addresses {
                Text("· addresses only").help("tofu show -json couldn’t be read, so the tree comes from tofu state list.")
            }
            Text("· \(date, format: .relative(presentation: .named))")
            Spacer(minLength: 4)
            ActionButton(MeridianCommands.refreshState, actions, iconSize: 11)
                .buttonStyle(.borderless)
        }
        .font(PaneStyle.chromeFont(size: 10.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 24)
    }
}
