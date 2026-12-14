import MeridianCore
import MeridianEditor
import MeridianFormats
import MeridianGit
import MeridianTofu
import SwiftUI

/// The thin bar along the bottom of the window, laid out as VS Code's
/// (ADR 0007). On the left the Git branch, how it stands against its
/// upstream ("↑ 2 ↓ 0") and the project's error and warning counts, the
/// first two opening Git popups (ADR 0024); on the right the OpenTofu workspace (in OpenTofu projects) and
/// the AWS profile, then the caret and the file's
/// language and format menus. It has no mode icons (ADR 0015): the branch
/// popup opens the Git pane, the AWS profile is information only (ADR 0016), the
/// pane's title row switches between the Explorer, OpenTofu and the
/// terminal, and the search field and the pane's show/hide button are in
/// the title bar. The file's path and who last
/// edited the caret's line are above the editor's text (`BlameHeader`).
struct StatusBar: View {
    let project: ProjectModel
    let app: AppModel

    static let height: CGFloat = 28
    /// Every item's text is this size: labels, counts, buttons and menus.
    static let fontSize: CGFloat = 11

    private var context: ActionContext { ActionContext(app: app, project: project) }
    private var textBuffer: Buffer? {
        project.editor.selected.flatMap { $0.content == .text ? $0 : nil }
    }

    var body: some View {
        HStack(spacing: 14) {
            branch
            syncStatus
            ProblemCounts(project: project)
            Spacer(minLength: 8)
            tofuWorkspace
            awsProfile
            if let buffer = textBuffer {
                if let documents = buffer.analysis?.documents, documents.count > 1 {
                    DocumentItem(buffer: buffer, documents: documents)
                }
                CaretStatus(buffer: buffer)
                FormatMenus(buffer: buffer, settings: app.settings)
            }
        }
        .font(PaneStyle.chromeFont(size: Self.fontSize))
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background(PaneStyle.background)
    }

    /// The checked-out branch, with VS Code's marks for local changes (`*`
    /// changed, `+` staged, `!` conflicts). A click opens the branch popup:
    /// the branch, its last commit and changes, Source Control, New
    /// Branch…, and the branches to switch to (ADR 0024).
    @ViewBuilder private var branch: some View {
        if let head = project.git.head {
            let git = project.git
            StatusMenuButton(sections: { GitPopups.branchSections(git) },
                             prepare: { await git.loadBranches() },
                             anchor: git.branchAnchor) {
                HStack(spacing: 4) {
                    ModeGlyph.git.view.scaleEffect(0.8)
                    Text(head.displayName + Self.changeMarks(git)).lineLimit(1)
                    if git.isBusy {
                        ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10)
                    }
                }
            }
            .fixedSize()
            .help(Self.branchHelp(head, git: git))
        }
    }

    /// `*` for work tree changes, `+` for staged ones, `!` for conflicts.
    private static func changeMarks(_ git: GitStore) -> String {
        var marks = ""
        if git.unstagedCount > 0 { marks += "*" }
        if git.stagedCount > 0 { marks += "+" }
        if git.conflictCount > 0 { marks += "!" }
        return marks
    }

    /// In projects with OpenTofu configuration, the cube and the workspace
    /// the window's commands use in the OpenTofu pane's root: the folder's
    /// selected one (`.terraform/environment`), or the workspace viewed
    /// through `TF_WORKSPACE` in orange (ADR 0004), since terminals opened
    /// earlier may be on another; "init needed" in orange when the root
    /// must be initialized first (Phase 10). Like the AWS profile it only
    /// reports (ADR 0016); the pane's OpenTofu tab opens the Tofu pane (ADR 0019).
    @ViewBuilder private var tofuWorkspace: some View {
        let tofu = project.tofu
        if tofu.hasConfiguration {
            let root = tofu.selectedRoot
            let viewed = tofu.viewedWorkspace
            let needsInit = root.map { tofu.status(of: $0).initStatus != .ready } ?? false
            let name = root.map { tofu.workspace(of: $0) } ?? TofuWorkspaces.defaultName
            HStack(spacing: 4) {
                ModeGlyph.tofu.icon(size: 12)
                Text(name)
                    .lineLimit(1)
                    .foregroundStyle(viewed == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                if needsInit {
                    Text("init needed").foregroundStyle(.orange).lineLimit(1)
                }
            }
            .help(helpText(root: root, workspace: name, viewed: viewed != nil, needsInit: needsInit))
            .accessibilityElement(children: .combine)
        }
    }

    private func helpText(root: TofuRoot?, workspace: String, viewed: Bool, needsInit: Bool) -> String {
        var text = root.map { "OpenTofu root \($0.displayName): " } ?? "OpenTofu: "
        text += viewed ? "viewing workspace \(workspace) in this window through TF_WORKSPACE."
                       : "workspace \(workspace)."
        if needsInit { text += " It needs tofu init (see the OpenTofu pane)." }
        return text
    }

    /// The AWS profile this window's commands and new terminals use, or
    /// "default" when none is chosen (the AWS CLI then uses its default
    /// profile). It only reports: clicking it leaves the side pane as it
    /// is (ADR 0016). There is no AWS pane (ADR 0017).
    private var awsProfile: some View {
        let profile = project.executionContext.awsProfile
        return HStack(spacing: 4) {
            Image(systemName: "cloud")
                .overlay(alignment: .topTrailing) {
                    if !app.environmentCredentialNames.isEmpty {
                        // ADR 0004: the warning stays in sight.
                        Circle().fill(.orange).frame(width: 5, height: 5).offset(x: 3, y: -2)
                    }
                }
            Text(profile ?? "default").lineLimit(1)
        }
        .help(app.environmentCredentialNames.isEmpty
              ? (profile.map { "AWS profile \($0)" }
                 ?? "No AWS profile chosen: the AWS CLI uses its default.")
              : CredentialWarning.text(app))
        .accessibilityElement(children: .combine)
    }

    /// Commits to push and pull, "↑ 2 ↓ 0", VS Code's sync item. A click
    /// opens the sync popup: the upstream and the counts, then Sync, Pull,
    /// Push and Fetch, which run in the background with their progress in
    /// the Git pane (ADR 0025); a spinner shows here meanwhile. A branch
    /// with no upstream shows a cloud and offers to publish instead.
    @ViewBuilder private var syncStatus: some View {
        if let sync = project.git.sync {
            let git = project.git
            StatusMenuButton(sections: { GitPopups.syncSections(git) }) {
                HStack(spacing: 4) {
                    switch sync {
                    case .tracking(_, let ahead, let behind):
                        Text("↑ \(ahead) ↓ \(behind)").monospacedDigit()
                    case .unpublished, .gone:
                        Image(systemName: "icloud.and.arrow.up")
                    }
                    if git.isSyncing {
                        ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10)
                    }
                }
            }
            .fixedSize()
            .disabled(git.isSyncing)
            .help(Self.syncHelp(sync, remote: git.publishRemote))
        }
    }

    private static func syncHelp(_ sync: GitSync, remote: String?) -> String {
        switch sync {
        case .tracking(let upstream, let ahead, let behind):
            "\(ahead) to push and \(behind) to pull with \(upstream), as of the last fetch. Click for Sync, Pull, Push and Fetch."
        case .unpublished:
            "This branch has no upstream. Click to publish it to \(remote ?? "origin")."
        case .gone(let upstream):
            "\(upstream) no longer exists on the remote. Click to publish the branch again."
        }
    }

    private static func branchHelp(_ head: GitHead, git: GitStore) -> String {
        let place = switch head {
        case .branch(let name): "On branch \(name)."
        case .detached(let hash): "Detached at \(hash)."
        }
        return place + " " + GitPopups.changeSummary(git) + ". Click for branches and actions."
    }
}

/// The project's error and warning counts, VS Code's problems item. A
/// click opens the Problems popup: each open file's problems, which jump
/// to their place (ADR 0026). `ProblemsStore` holds them; YAML and JSON
/// checks fill it now, `tofu validate` in Phase 11.
private struct ProblemCounts: View {
    let project: ProjectModel

    var body: some View {
        let problems = project.problems
        StatusMenuButton(sections: { ProblemsPopup.sections(project) }, anchor: problems.anchor) {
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
        }
        .fixedSize()
        .lineLimit(1)
        .help(problems.errorCount + problems.warningCount == 0
              ? "No problems in the open YAML and JSON files"
              : "\(problems.errorCount) errors, \(problems.warningCount) warnings. Click to list them.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(problems.errorCount) errors, \(problems.warningCount) warnings")
    }
}

/// The rows of the Problems popup, built when it opens.
@MainActor enum ProblemsPopup {
    /// The most rows it lists; the popup is a menu, not a report.
    static let limit = 40

    static func sections(_ project: ProjectModel) -> [StatusMenuSection] {
        let files = project.problems.files
        guard !files.isEmpty else {
            return [StatusMenuSection(items: [.info("No problems", detail: "in open files and the last tofu validate")])]
        }
        var sections: [StatusMenuSection] = []
        var shown = 0
        let total = files.reduce(0) { $0 + $1.diagnostics.count }
        for file in files where shown < limit {
            let rows = file.diagnostics.prefix(limit - shown).map { diagnostic in
                StatusMenuItem(
                    title: truncate(diagnostic.message, 72), detail: "\(diagnostic.line):\(diagnostic.column)",
                    key: "\(file.path):\(diagnostic.line):\(diagnostic.column):\(diagnostic.message)",
                    icon: diagnostic.severity == .error
                        ? ("xmark.circle.fill", Color(nsColor: Ayu.error.color))
                        : ("exclamationmark.triangle.fill", Color(nsColor: Ayu.warning.color))
                ) {
                    project.open(file.path, line: diagnostic.line, column: diagnostic.column)
                }
            }
            shown += rows.count
            sections.append(StatusMenuSection(title: file.path, items: rows))
        }
        if shown < total {
            sections.append(StatusMenuSection(items: [.info("\(total - shown) more", detail: "Go › Next Problem")]))
        }
        return sections
    }

    private static func truncate(_ text: String, _ length: Int) -> String {
        text.count > length ? text.prefix(length - 1) + "…" : text
    }
}

/// In a YAML file with several documents (a Kubernetes bundle), the
/// document the caret is in, "Deployment/api"; a click lists them all to
/// jump to. Meridian has no breadcrumbs bar, so this status item is where
/// the document list lives (ADR 0026).
private struct DocumentItem: View {
    let buffer: Buffer
    let documents: [YAMLDocumentInfo]

    var body: some View {
        let current = documents.last { $0.line <= buffer.cursor.line } ?? documents[0]
        StatusMenuButton {
            [StatusMenuSection(title: "\(documents.count) Documents", items: documents.map { document in
                StatusMenuItem(title: document.title, detail: "Ln \(document.line)",
                               isChecked: document.index == current.index, key: "doc:\(document.index)") {
                    buffer.editorView?.goTo(line: document.line)
                }
            })]
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.on.doc")
                Text(current.title).lineLimit(1)
            }
        }
        .fixedSize()
        .help("Document \(current.index + 1) of \(documents.count). Click to jump to another.")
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

/// The selected file's language, in Ayu's orange, then its indentation,
/// encoding and line endings.
/// The last three open `StatusMenuPopup`s, above the bar and inside the
/// window, that change this file only.
private struct FormatMenus: View {
    let buffer: Buffer
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 14) {
            Text(buffer.language.name)
                .foregroundStyle(PaneStyle.orange)
            indentationMenu
            encodingMenu
            lineEndingMenu
        }
        .lineLimit(1)
    }

    private var tabWidth: Int { buffer.indentation?.width ?? settings.tabWidth }
    private var insertSpaces: Bool { buffer.indentation?.insertSpaces ?? settings.insertSpaces }

    private var indentationMenu: some View {
        StatusMenuButton {
            var sections = [
                StatusMenuSection(title: "Indent Using", items: [true, false].map { spaces in
                    StatusMenuItem(title: spaces ? "Spaces" : "Tabs", isChecked: insertSpaces == spaces) {
                        buffer.indentation = .init(width: tabWidth, insertSpaces: spaces)
                    }
                }),
                StatusMenuSection(title: "Width", items: [2, 4, 8].map { width in
                    StatusMenuItem(title: "\(width)", isChecked: tabWidth == width) {
                        buffer.indentation = .init(width: width, insertSpaces: insertSpaces)
                    }
                }),
            ]
            if buffer.indentation != nil {
                sections.append(StatusMenuSection(items: [
                    StatusMenuItem(title: "Use Settings") { buffer.indentation = nil },
                ]))
            }
            return sections
        } label: {
            Text(insertSpaces ? "Spaces: \(tabWidth)" : "Tabs: \(tabWidth)")
        }
        .fixedSize()
        .help("Indentation for this file")
    }

    private var encodingMenu: some View {
        StatusMenuButton {
            [StatusMenuSection(title: "Save With Encoding", items: TextFormat.Encoding.allCases.map { encoding in
                StatusMenuItem(title: encoding.displayName, isChecked: encoding == buffer.format.encoding) {
                    var format = buffer.format
                    format.encoding = encoding
                    // UTF-16 needs a BOM to be recognized; UTF-8 does without.
                    format.hasBOM = encoding == .utf16LittleEndian || encoding == .utf16BigEndian
                    buffer.setFormat(format)
                }
            })]
        } label: {
            Text(buffer.format.encoding.displayName + (buffer.format.hasBOM && buffer.format.encoding == .utf8 ? " BOM" : ""))
        }
        .fixedSize()
        .help("Encoding, applied on the next save")
    }

    private var lineEndingMenu: some View {
        StatusMenuButton {
            [StatusMenuSection(title: "Line Endings", items: TextFormat.LineEnding.allCases.map { ending in
                StatusMenuItem(title: ending.displayName, isChecked: ending == buffer.format.lineEnding) {
                    var format = buffer.format
                    format.lineEnding = ending
                    buffer.setFormat(format)
                }
            })]
        } label: {
            Text(buffer.format.lineEnding.displayName + (buffer.hadMixedLineEndings ? " (mixed)" : ""))
        }
        .fixedSize()
        .help(buffer.hadMixedLineEndings
              ? "The file mixes line endings; saving uses \(buffer.format.lineEnding.displayName) throughout."
              : "Line endings, applied on the next save")
    }
}
