import MeridianCore
import MeridianEditor
import MeridianGit
import SwiftUI

/// The thin bar along the bottom of the window, and the one place for
/// controls that change what the window shows (ADR 0007). On the left the
/// Git branch, the AWS profile, the caret and who last edited the caret's
/// line; on the right the selected file's path, language and format menus,
/// then the side pane's controls: the Files and Tofu mode icons and the
/// terminal toggle, all drawn at `iconSize`. Git and AWS have no icon
/// there: the branch and profile on the left open those panes. The file
/// filter's magnifying glass is in the Explorer's title row.
struct StatusBar: View {
    let project: ProjectModel
    let app: AppModel

    static let height: CGFloat = 28
    /// Every icon-only control here (and the Explorer's magnifying glass)
    /// fits this square, so SF Symbols and drawn glyphs match in size.
    static let iconSize: CGFloat = 13

    private var context: ActionContext { ActionContext(app: app, project: project) }
    private var textBuffer: Buffer? {
        project.editor.selected.flatMap { $0.content == .text ? $0 : nil }
    }

    var body: some View {
        HStack(spacing: 14) {
            branch
            awsProfile
            if let buffer = textBuffer {
                CaretStatus(buffer: buffer)
                if project.git.isRepository && !buffer.isLargeFile {
                    BlameStatus(buffer: buffer, git: project.git, context: project.executionContext)
                }
            }
            Spacer(minLength: 8)
            if let buffer = project.editor.selected {
                Text(buffer.path)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .layoutPriority(-1)
                    .help(buffer.path)
            }
            if let buffer = textBuffer {
                FormatMenus(buffer: buffer, settings: app.settings)
            }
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

/// Who last changed the caret's line and when, VS Code's "last edited by"
/// item: "Ada Lovelace (3 weeks ago)" beside a commit glyph, with the
/// commit's address, date, hash and summary in the tooltip.
///
/// The whole file is blamed once and kept, so moving the caret costs a
/// lookup. It is blamed again, after a short pause, when the caret moves
/// in a buffer edited since (git blames the unsaved text, so line numbers
/// match and edited lines read "Not committed yet") or when the git folder
/// changes (a commit in the terminal, say). Untracked files show nothing.
private struct BlameStatus: View {
    let buffer: Buffer
    let git: GitStore
    let context: ExecutionContext

    /// What a blame was taken of; a different key means it is out of date.
    private struct Key: Equatable {
        let buffer: UUID
        let url: URL
        let generation: Int
        let revision: Int
    }

    /// A blame and what it was taken of. `blame` is nil when git had none
    /// (an untracked file), so that answer is kept too and not asked again.
    private struct Blamed {
        let key: Key
        let blame: GitBlame?
    }

    /// Restarts `refresh` when the caret, the file or the repository moves.
    private struct TaskID: Equatable {
        let buffer: UUID
        let url: URL
        let cursor: Buffer.Cursor
        let isDirty: Bool
        let revision: Int
    }

    @State private var blamed: Blamed?

    var body: some View {
        Group {
            if blamed?.key.buffer == buffer.id, let commit = blamed?.blame?.commit(atLine: buffer.cursor.line) {
                HStack(spacing: 4) {
                    CommitGlyph()
                        .stroke(style: StrokeStyle(lineWidth: 1.25 * StatusBar.iconSize / 16, lineCap: .round))
                        .frame(width: StatusBar.iconSize, height: StatusBar.iconSize)
                    Text(Self.label(commit)).lineLimit(1)
                }
                .help(Self.help(commit))
            } else {
                // `.task` needs a view to hang on: an empty `Group` never starts it.
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .task(id: TaskID(buffer: buffer.id, url: buffer.url, cursor: buffer.cursor,
                         isDirty: buffer.isDirty, revision: git.revision)) {
            await refresh()
        }
    }

    /// Blames the file again if the kept blame is out of date: at once for
    /// a newly selected file, after a pause for edits (so typing doesn't run
    /// git on every key; the next caret move cancels the wait).
    private func refresh() async {
        let key = Key(buffer: buffer.id, url: buffer.url, generation: buffer.generation, revision: git.revision)
        guard blamed?.key != key else { return }
        if blamed?.key.buffer == key.buffer && blamed?.key.url == key.url {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return }
        }
        let contents = buffer.isDirty ? buffer.text.flatMap { try? TextFile.encode($0, format: buffer.format) } : nil
        let blame = await git.blame(buffer.url, contents: contents, context: context)
        if Task.isCancelled { return }
        blamed = Blamed(key: key, blame: blame)
    }

    static func label(_ commit: GitBlame.Commit) -> String {
        if commit.isUncommitted { return "Not committed yet" }
        return "\(commit.author) (\(commit.authorTime.formatted(.relative(presentation: .numeric))))"
    }

    static func help(_ commit: GitBlame.Commit) -> String {
        if commit.isUncommitted { return "This line has changes that are not committed yet." }
        let date = commit.authorTime.formatted(date: .long, time: .shortened)
        return "\(commit.author) <\(commit.authorMail)>, \(date)\n\n\(commit.summary)\n\n\(commit.shortHash)"
    }
}

/// VS Code's commit icon: a ring on a horizontal line, drawn on the 16-point
/// grid the other glyphs use (`ModeGlyph`).
private struct CommitGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.addEllipse(in: CGRect(x: center.x - 3.25 * s, y: center.y - 3.25 * s, width: 6.5 * s, height: 6.5 * s))
        path.move(to: CGPoint(x: rect.minX + 1 * s, y: center.y))
        path.addLine(to: CGPoint(x: center.x - 3.25 * s, y: center.y))
        path.move(to: CGPoint(x: center.x + 3.25 * s, y: center.y))
        path.addLine(to: CGPoint(x: rect.minX + 15 * s, y: center.y))
        return path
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
