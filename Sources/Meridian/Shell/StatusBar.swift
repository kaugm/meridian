import MeridianCore
import MeridianEditor
import MeridianGit
import SwiftUI

/// The thin bar along the bottom of the window, and the one place for
/// controls that change what the window shows (ADR 0007), laid out as
/// VS Code's. On the left the Git branch, how it stands against its
/// upstream ("↑ 2 ↓ 0", a click syncs) and the project's error and warning
/// counts; on the right the selected file's path, the caret, the file's
/// language and format menus, the AWS profile, then the side pane's
/// controls: the Files and Tofu mode icons and the terminal toggle, all
/// drawn at `iconSize`. Git and AWS have no icon there: the branch and
/// profile open those panes. Who last edited the caret's line is above the
/// editor's text (`BlameHeader`). The file filter's magnifying glass is in
/// the Explorer's title row.
struct StatusBar: View {
    let project: ProjectModel
    let app: AppModel

    static let height: CGFloat = 28
    /// Every icon-only control here (and the Explorer's magnifying glass)
    /// fits this square, so SF Symbols and drawn glyphs match in size.
    static let iconSize: CGFloat = 13

    @State private var confirmingSync = false

    private var context: ActionContext { ActionContext(app: app, project: project) }
    private var textBuffer: Buffer? {
        project.editor.selected.flatMap { $0.content == .text ? $0 : nil }
    }

    var body: some View {
        HStack(spacing: 14) {
            branch
            syncStatus
            ProblemCounts(problems: project.problems)
            Spacer(minLength: 8)
            if let buffer = project.editor.selected {
                Text(buffer.path)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .layoutPriority(-1)
                    .help(buffer.path)
            }
            if let buffer = textBuffer {
                CaretStatus(buffer: buffer)
                FormatMenus(buffer: buffer, settings: app.settings)
            }
            awsProfile
            paneControls
        }
        .font(PaneStyle.chromeFont(size: 11))
        .foregroundStyle(.secondary)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // Menus ignore `.font`; the control size brings them down to caption size.
        .controlSize(.mini)
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background(PaneStyle.background)
    }

    /// The checked-out branch; clicking it opens the Git pane.
    @ViewBuilder private var branch: some View {
        if let head = project.git.head {
            Button {
                project.show(.git)
            } label: {
                HStack(spacing: 4) {
                    ModeGlyph.git.view.scaleEffect(0.8)
                    Text(head.displayName).lineLimit(1)
                }
            }
            .help(Self.branchHelp(head))
        }
    }

    /// The AWS profile this window's commands and new terminals use, or
    /// "default" when none is chosen (the AWS CLI then uses its default
    /// profile); clicking it opens the AWS pane.
    private var awsProfile: some View {
        let profile = project.executionContext.awsProfile
        return Button {
            project.show(.aws)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: ProjectState.SidebarMode.aws.systemImage)
                    .overlay(alignment: .topTrailing) {
                        if !app.environmentCredentialNames.isEmpty {
                            // ADR 0004: the warning stays in sight with the AWS pane closed.
                            Circle().fill(.orange).frame(width: 5, height: 5).offset(x: 3, y: -2)
                        }
                    }
                Text(profile ?? "default").lineLimit(1)
            }
        }
        .help(app.environmentCredentialNames.isEmpty
              ? (profile.map { "AWS profile \($0). Click to show the AWS pane." }
                 ?? "No AWS profile chosen: the AWS CLI uses its default. Click to show the AWS pane.")
              : CredentialWarning.text(app))
    }

    /// Commits to push and pull, "↑ 2 ↓ 0", VS Code's sync item. A click
    /// asks, then pulls and pushes in a terminal tab (git may want
    /// credentials there). A branch with no upstream shows a cloud and
    /// publishes instead.
    @ViewBuilder private var syncStatus: some View {
        if let sync = project.git.sync {
            Button {
                confirmingSync = true
            } label: {
                HStack(spacing: 4) {
                    switch sync {
                    case .tracking(_, let ahead, let behind):
                        Text("↑ \(ahead) ↓ \(behind)").monospacedDigit()
                    case .unpublished, .gone:
                        Image(systemName: "icloud.and.arrow.up")
                    }
                    if project.git.isSyncing {
                        ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10)
                    }
                }
            }
            .disabled(project.git.isSyncing)
            .help(Self.syncHelp(sync, remote: project.git.publishRemote))
            .confirmationDialog(Self.syncQuestion(sync, branch: project.git.head?.displayName ?? "",
                                                  remote: project.git.publishRemote ?? "origin"),
                                isPresented: $confirmingSync) {
                Button(Self.syncConfirm(sync)) {
                    Task { await project.git.syncWithRemote() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It runs in a terminal tab, where git can ask for credentials.")
            }
        }
    }

    private static func syncHelp(_ sync: GitSync, remote: String?) -> String {
        switch sync {
        case .tracking(let upstream, let ahead, let behind):
            "\(ahead) to push and \(behind) to pull with \(upstream), as of the last fetch. Click to sync."
        case .unpublished:
            "This branch has no upstream. Click to publish it to \(remote ?? "origin")."
        case .gone(let upstream):
            "\(upstream) no longer exists on the remote. Click to publish the branch again."
        }
    }

    private static func syncQuestion(_ sync: GitSync, branch: String, remote: String) -> String {
        switch sync {
        case .tracking(let upstream, let ahead, _):
            ahead > 0 ? "Pull and push commits from and to \(upstream)?" : "Pull commits from \(upstream)?"
        case .unpublished, .gone:
            "Publish \(branch) to \(remote)?"
        }
    }

    private static func syncConfirm(_ sync: GitSync) -> String {
        if case .tracking = sync { return "Sync" }
        return "Publish Branch"
    }

    private static func branchHelp(_ head: GitHead) -> String {
        switch head {
        case .branch(let name): "On branch \(name). Click to show the Git pane."
        case .detached(let hash): "Detached at \(hash). Click to show the Git pane."
        }
    }

    /// Modes without a status item of their own on the left.
    private static let iconModes: [ProjectState.SidebarMode] = [.files, .tofu]

    /// Modes and terminal: icon-only buttons, the active one in the accent.
    private var paneControls: some View {
        HStack(spacing: 2) {
            ForEach(Self.iconModes, id: \.self) { mode in
                // `sidebarModes` is built from `allCases`, in order.
                let index = ProjectState.SidebarMode.allCases.firstIndex(of: mode)!
                control(MeridianCommands.sidebarModes[index],
                        active: project.state.sidebarVisible && project.state.sidebarMode == mode)
            }
            control(MeridianCommands.toggleTerminalPane, active: project.state.terminalVisible)
        }
    }

    private func control(_ action: MeridianAction, active: Bool) -> some View {
        ActionButton(action, context, iconSize: Self.iconSize)
            .foregroundStyle(active ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(.tertiary))
            .frame(width: 24, height: Self.height)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The project's error and warning counts, VS Code's problems item. The
/// counts come from `ProblemsStore`, which later phases fill.
private struct ProblemCounts: View {
    let problems: ProblemsStore

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                Image(systemName: "xmark.circle")
                Text("\(problems.errorCount)").monospacedDigit()
            }
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle")
                Text("\(problems.warningCount)").monospacedDigit()
            }
        }
        .lineLimit(1)
        .help(problems.errorCount + problems.warningCount == 0
              ? "No problems found. YAML, JSON and OpenTofu checks arrive with Phases 08 and 11."
              : "\(problems.errorCount) errors, \(problems.warningCount) warnings")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(problems.errorCount) errors, \(problems.warningCount) warnings")
    }
}

/// Caret position and selection length, and the large-file notice.
private struct CaretStatus: View {
    let buffer: Buffer

    var body: some View {
        HStack(spacing: 14) {
            Text("Ln \(buffer.cursor.line), Col \(buffer.cursor.column)")
                .monospacedDigit()
            if buffer.cursor.selectionLength > 0 {
                Text("\(buffer.cursor.selectionLength) selected").monospacedDigit()
            }
            if buffer.isLargeFile {
                Label("Large file", systemImage: "tortoise")
                    .help("Files over \(formatByteCount(TextFile.largeFileThreshold)) open as plain text: "
                          + "wrapping and highlighting are off.")
            }
        }
        .lineLimit(1)
    }
}

/// The selected file's language, indentation, encoding and line endings.
/// The last three are menus that change this file only.
private struct FormatMenus: View {
    let buffer: Buffer
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 14) {
            Text(buffer.language.name)
            indentationMenu
            encodingMenu
            lineEndingMenu
        }
        .lineLimit(1)
    }

    private var tabWidth: Int { buffer.indentation?.width ?? settings.tabWidth }
    private var insertSpaces: Bool { buffer.indentation?.insertSpaces ?? settings.insertSpaces }

    private var indentationMenu: some View {
        Menu(insertSpaces ? "Spaces: \(tabWidth)" : "Tabs: \(tabWidth)") {
            Picker("Indent Using", selection: Binding(
                get: { insertSpaces },
                set: { buffer.indentation = .init(width: tabWidth, insertSpaces: $0) }
            )) {
                Text("Spaces").tag(true)
                Text("Tabs").tag(false)
            }
            .pickerStyle(.inline)
            Picker("Width", selection: Binding(
                get: { tabWidth },
                set: { buffer.indentation = .init(width: $0, insertSpaces: insertSpaces) }
            )) {
                ForEach([2, 4, 8], id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.inline)
            if buffer.indentation != nil {
                Divider()
                Button("Use Settings") { buffer.indentation = nil }
            }
        }
        .fixedSize()
        .help("Indentation for this file")
    }

    private var encodingMenu: some View {
        Menu(buffer.format.encoding.displayName + (buffer.format.hasBOM && buffer.format.encoding == .utf8 ? " BOM" : "")) {
            Text("Save With Encoding")
            ForEach(TextFormat.Encoding.allCases, id: \.self) { encoding in
                Button(encoding.displayName) {
                    var format = buffer.format
                    format.encoding = encoding
                    // UTF-16 needs a BOM to be recognized; UTF-8 does without.
                    format.hasBOM = encoding == .utf16LittleEndian || encoding == .utf16BigEndian
                    buffer.setFormat(format)
                }
                .disabled(encoding == buffer.format.encoding)
            }
        }
        .fixedSize()
        .help("Encoding, applied on the next save")
    }

    private var lineEndingMenu: some View {
        Menu(buffer.format.lineEnding.displayName + (buffer.hadMixedLineEndings ? " (mixed)" : "")) {
            ForEach(TextFormat.LineEnding.allCases, id: \.self) { ending in
                Button(ending.displayName) {
                    var format = buffer.format
                    format.lineEnding = ending
                    buffer.setFormat(format)
                }
                .disabled(ending == buffer.format.lineEnding)
            }
        }
        .fixedSize()
        .help(buffer.hadMixedLineEndings
              ? "The file mixes line endings; saving uses \(buffer.format.lineEnding.displayName) throughout."
              : "Line endings, applied on the next save")
    }
}
