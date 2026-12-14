import MeridianCore
import MeridianEditor
import MeridianGit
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
            ProblemCounts(problems: project.problems)
            Spacer(minLength: 8)
            tofuWorkspace
            awsProfile
            if let buffer = textBuffer {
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
    /// the window's commands use: "default", or the workspace it views
    /// through `TF_WORKSPACE` in orange (ADR 0004), since terminals opened
    /// earlier may be on another. Like the AWS profile it only reports
    /// (ADR 0016); the pane's OpenTofu tab opens the Tofu pane (ADR 0019).
    @ViewBuilder private var tofuWorkspace: some View {
        if project.tofu.hasConfiguration {
            let workspace = project.executionContext.tofuWorkspace
            HStack(spacing: 4) {
                ModeGlyph.tofu.icon(size: 12)
                Text(workspace ?? "default")
                    .lineLimit(1)
                    .foregroundStyle(workspace == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
            .help(workspace.map { "OpenTofu workspace \($0), viewed in this window through TF_WORKSPACE." }
                  ?? "OpenTofu workspace: default")
            .accessibilityElement(children: .combine)
        }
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
