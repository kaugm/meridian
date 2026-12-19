import MeridianCore
import MeridianEditor
import MeridianFormats
import MeridianGit
import MeridianTofu
import SwiftUI

/// The bar along the bottom of the window, laid out as VS Code's
/// (ADR 0007). On the left the Git branch, how it stands against its
/// upstream ("↑ 2 ↓ 0") and the focused file's error and warning counts, the
/// first two opening Git popups (ADR 0024); they always show, with the
/// branch reading "null" in a folder that isn't a Git repository yet. On
/// the right the caret, which opens Go to Line, then the file's language
/// and format menus. It shows no OpenTofu or AWS items: the OpenTofu tab
/// appears in the pane's title row once `tofu init` has run. It has no
/// mode icons (ADR 0015). Last on the right, always shown, is the small
/// icon that says whether the side pane shows and toggles it (ADR 0042).
/// The file's path is above the editor's text (`FilePathHeader`).
struct StatusBar: View {
    let project: ProjectModel
    let app: AppModel
    @Environment(\.windowEdgeInset) private var edgeInset

    /// The items are centred in it on one line (ADR 0045).
    static let height: CGFloat = 36
    /// Every item's text is this size: labels, counts, buttons and menus.
    static let fontSize: CGFloat = 11
    /// The empty space beside the branch and pane icons in their squares,
    /// taken off the bar's inset so the icons themselves, not the squares,
    /// start and end with the line above (ADR 0042).
    private static let branchIconMargin: CGFloat = 3.3
    private static let paneIconMargin: CGFloat = 2.7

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
            if let buffer = textBuffer {
                if let documents = buffer.analysis?.documents, documents.count > 1 {
                    DocumentItem(buffer: buffer, documents: documents)
                }
                CaretStatus(buffer: buffer, editor: project.editor)
                FormatMenus(buffer: buffer, settings: app.settings)
            }
            paneToggle
        }
        .font(PaneStyle.chromeFont(size: Self.fontSize))
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
        .padding(.leading, edgeInset - Self.branchIconMargin)
        .padding(.trailing, edgeInset - Self.paneIconMargin)
        .frame(height: Self.height)
        .background(PaneStyle.background)
    }

    /// Shows and hides the side pane; filled on the right while it shows.
    /// The icon is about 11 points, as high as the text beside it, in a
    /// larger square that takes the click.
    private var paneToggle: some View {
        ActionButton(MeridianCommands.togglePane, context, iconSize: 16, iconScale: 0.7,
                     glyph: project.isSidePaneVisible ? .paneShown : .paneHidden)
    }

    /// The checked-out branch, with VS Code's marks for local changes (`*`
    /// changed, `+` staged, `!` conflicts). A click opens the branch popup:
    /// the branch, its last commit and changes, Source Control, New
    /// Branch…, and the branches to switch to (ADR 0024). It always shows:
    /// outside a Git repository the branch reads "null" and the popup
    /// offers to initialize one.
    private var branch: some View {
        let git = project.git
        return StatusMenuButton(sections: { git.head == nil ? Self.noRepositorySections(git) : GitPopups.branchSections(git) },
                                prepare: { if git.head != nil { await git.loadBranches() } },
                                anchor: git.branchAnchor) {
            HStack(spacing: 4) {
                ModeGlyph.git.view.scaleEffect(0.8)
                Text((git.head?.displayName ?? "null") + Self.changeMarks(git)).lineLimit(1)
                if git.isBusy {
                    ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10)
                }
            }
        }
        .fixedSize()
        .help(git.head.map { Self.branchHelp($0, git: git) }
              ?? "This folder isn't a Git repository. Click to initialize one.")
    }

    /// The branch popup outside a repository: what is missing and how to
    /// fix it.
    private static func noRepositorySections(_ git: GitStore) -> [StatusMenuSection] {
        [
            StatusMenuSection(items: [.info("Not a Git repository", detail: "branch: null")]),
            StatusMenuSection(items: [
                StatusMenuItem(title: "Initialize Repository") {
                    Task { await git.initializeRepository() }
                },
                StatusMenuItem(title: "Show Source Control") { git.showPane() },
            ]),
        ]
    }

    /// `*` for work tree changes, `+` for staged ones, `!` for conflicts.
    private static func changeMarks(_ git: GitStore) -> String {
        var marks = ""
        if git.unstagedCount > 0 { marks += "*" }
        if git.stagedCount > 0 { marks += "+" }
        if git.conflictCount > 0 { marks += "!" }
        return marks
    }

    /// Commits to push and pull, "↑ 2 ↓ 0", VS Code's sync item. A click
    /// opens the sync popup: the upstream and the counts, then Sync, Pull,
    /// Push and Fetch, which run in the background with their progress in
    /// the Git pane (ADR 0025); a spinner shows here meanwhile. A branch
    /// with no upstream shows a cloud and offers to publish instead.
    private var syncStatus: some View {
        let git = project.git
        let sync = git.sync
        return StatusMenuButton(sections: { git.sync == nil ? Self.noUpstreamSections(git) : GitPopups.syncSections(git) }) {
            HStack(spacing: 4) {
                switch sync {
                case .tracking(_, let ahead, let behind):
                    Text("↑ \(ahead) ↓ \(behind)").monospacedDigit()
                case .unpublished, .gone:
                    Image(systemName: "icloud.and.arrow.up")
                case nil:
                    Text("↑ 0 ↓ 0").monospacedDigit()
                }
                if git.isSyncing {
                    ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 10, height: 10)
                }
            }
        }
        .fixedSize()
        .disabled(git.isSyncing)
        .help(sync.map { Self.syncHelp($0, remote: git.publishRemote) }
              ?? (git.head == nil ? "No Git repository, so nothing to push or pull."
                                  : "Nothing to push or pull."))
    }

    /// The sync popup with no upstream to compare against (no repository,
    /// or no commits yet).
    private static func noUpstreamSections(_ git: GitStore) -> [StatusMenuSection] {
        [StatusMenuSection(items: [
            .info(git.head == nil ? "Not a Git repository" : "No upstream", detail: "0 to push · 0 to pull"),
        ])]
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

/// The focused file's error and warning counts (ADR 0038), 0 and 0 when
/// no file is open. A click opens the Problems popup, whose rows jump to
/// their place, or which says what checked the file when it has none.
private struct ProblemCounts: View {
    let project: ProjectModel

    var body: some View {
        let problems = project.problems
        let file = project.editor.selected
        let counts = file.map { problems.counts(for: $0.path) } ?? (errors: 0, warnings: 0)
        StatusMenuButton(sections: { ProblemsPopup.sections(project) }, anchor: problems.anchor) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Image(systemName: "xmark.circle")
                    Text("\(counts.errors)").monospacedDigit()
                }
                HStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("\(counts.warnings)").monospacedDigit()
                }
            }
        }
        .fixedSize()
        .lineLimit(1)
        .help(Self.help(file: file?.name, errors: counts.errors, warnings: counts.warnings))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(counts.errors) errors, \(counts.warnings) warnings")
    }

    private static func help(file: String?, errors: Int, warnings: Int) -> String {
        guard let file else { return "Errors and warnings in the focused file" }
        return errors + warnings == 0
            ? "No problems found in \(file). Click to see what checked it."
            : "\(errors) errors, \(warnings) warnings in \(file). Click to list them."
    }
}

/// The rows of the Problems popup, built when it opens.
@MainActor enum ProblemsPopup {
    /// The most rows it lists. The popup scrolls when they don't fit the
    /// window, so this only bounds the work of building a huge list; Go ›
    /// Next Problem still reaches the rest.
    static let limit = 500

    /// The focused file's problems, as the status bar counts them. With
    /// `includesValidation`, the other files `tofu validate` found problems
    /// in follow: it checks a whole root, and an error elsewhere in it
    /// mustn't read as "No problems".
    static func sections(_ project: ProjectModel, includesValidation: Bool = false) -> [StatusMenuSection] {
        let problems = project.problems
        let focused = project.editor.selected
        var files: [ProblemsStore.FileProblems] = []
        if let path = focused?.path {
            let diagnostics = problems.diagnostics(for: path)
            if !diagnostics.isEmpty { files.append(.init(path: path, diagnostics: diagnostics)) }
        }
        if includesValidation {
            for path in problems.paths(from: .tofu).sorted() where path != focused?.path {
                files.append(.init(path: path, diagnostics: problems.diagnostics(for: path, from: .tofu)))
            }
        }
        guard !files.isEmpty else {
            let detail = includesValidation ? "from tofu validate"
                : focused.map { project.lint.coverage(of: $0) } ?? "no file is open"
            return [StatusMenuSection(items: [.info("No problems", detail: detail)])]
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

/// Caret position ("24:12") and selection length, and the large-file notice. A
/// click on the position opens Go to Line, a small popup above it that
/// takes ":LINE:COLUMN" (or "LINE", "LINE:COLUMN") and moves the caret
/// on Return; Command-L opens the same popup.
private struct CaretStatus: View {
    let buffer: Buffer
    let editor: EditorStore

    @State private var anchor = StatusMenuAnchor()

    var body: some View {
        HStack(spacing: 14) {
            Button {
                open()
            } label: {
                Text(verbatim: "\(buffer.cursor.line):\(buffer.cursor.column)")
                    .monospacedDigit()
                    .accessibilityLabel("Line \(buffer.cursor.line), column \(buffer.cursor.column)")
            }
            .background(StatusMenuAnchorView(anchor: anchor))
            .help("Go to Line and Column (Command-L)")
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
        .onAppear { editor.goToLinePopup = { open() } }
        .onDisappear { editor.goToLinePopup = nil }
    }

    /// Opens the popup; false when the item isn't in a window yet.
    @discardableResult private func open() -> Bool {
        guard let view = anchor.view, let window = view.window else { return false }
        let editor = editor
        let line = buffer.cursor.line
        let column = buffer.cursor.column
        StatusMenuPopup.present(id: GoToLinePopup.id, in: window, size: NSSize(width: 240, height: 58),
                                placement: .statusBar(view), onClose: {}) {
            GoToLinePopup(placeholder: ":\(line):\(column)") { input in
                StatusMenuPopup.dismiss(id: GoToLinePopup.id)
                editor.goTo(input)
            }
        }
        return true
    }
}

/// The Go to Line popup's content: one field that starts with ":", and a
/// hint. Return jumps; Escape closes the popup.
private struct GoToLinePopup: View {
    static let id = "goToLine"

    let placeholder: String
    let submit: (String) -> Void

    @State private var text = ":"
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(PaneStyle.chromeFont(size: StatusBar.fontSize + 1))
                .focused($focused)
                .onSubmit { submit(text) }
            Text("Type :line:column and press Return")
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { DispatchQueue.main.async { focused = true } }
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
