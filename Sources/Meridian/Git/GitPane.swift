import AppKit
import MeridianCore
import MeridianGit
import SwiftUI

/// The side pane's Source Control mode, laid out as a page of plain text
/// (ADR 0040): the branch, a running fetch, pull or push, the last failure,
/// then the staged files, the changes and the recent commits. The whole
/// History and the Branches list (Phase 07, ADR 0025) open in the page's
/// place from the menus. Before that it checks that git is installed and that the project is in a repository, offering
/// to create one if not. The pane's context menu lists every Git action
/// (ADR 0017: there is no Git menu).
struct GitPane: View {
    let project: ProjectModel
    let app: AppModel

    private var git: GitStore { project.git }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .popupContextMenu {
                StatusMenuSection.sections(for: MeridianCommands.actions(for: .git), ActionContext(app: app, project: project))
            }
            .task { await app.tools.check(.git) }
    }

    @ViewBuilder private var content: some View {
        switch app.tools.status(of: .git) {
        case .unknown:
            ProgressView().controlSize(.small)
        case .missing:
            ToolMissingView(tool: .git, app: app)
        case .found:
            if git.isDetecting {
                ProgressView().controlSize(.small)
            } else if git.isRepository {
                GitRepositoryView(git: git)
            } else {
                noRepository
            }
        }
    }

    private var noRepository: some View {
        ContentUnavailableView {
            Label("No Repository", systemImage: "arrow.triangle.branch")
        } description: {
            Text("\(project.ref.name) isn’t in a Git repository.")
        } actions: {
            Button("Initialize Repository…") { git.isConfirmingInit = true }
        }
        .confirmationDialog("Initialize a Git repository in \(project.ref.name)?",
                            isPresented: Binding(get: { git.isConfirmingInit }, set: { git.isConfirmingInit = $0 })) {
            Button("Initialize Repository") { Task { await git.initializeRepository() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This runs git init in \(project.ref.displayPath).")
        }
    }
}

// MARK: - Repository

/// The branch line, a fetch, pull or push in progress, the last failure
/// (with Retry in Terminal when git needed credentials), and the page, or
/// History or Branches with a line that leads back to it.
private struct GitRepositoryView: View {
    let git: GitStore

    var body: some View {
        VStack(spacing: 0) {
            BranchLine(git: git)
            if let operation = git.remoteOperation {
                RemoteProgressLine(git: git, operation: operation)
            }
            if let error = git.lastError {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        CommandFailureView(error: error)
                        Spacer(minLength: 0)
                        Button { git.lastError = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless)
                            .help("Dismiss")
                    }
                    if git.terminalRetry != nil {
                        HStack(spacing: 8) {
                            Button("Retry in Terminal") { Task { await git.retryInTerminal() } }
                                .controlSize(.small)
                            Text("git couldn’t ask for credentials here.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .background(.red.opacity(0.06))
            }
            Color.clear.frame(height: PaneText.lineHeight)
            switch git.paneView {
            case .changes:
                GitPage(git: git)
            case .history:
                BackLine(git: git)
                HistoryView(git: git)
            case .branches:
                BackLine(git: git)
                BranchesView(git: git)
            }
        }
    }
}

/// `‹ History`: what shows in the page's place; a click goes back to it.
private struct BackLine: View {
    let git: GitStore

    var body: some View {
        Button { git.paneView = .changes } label: {
            HStack(spacing: 6) {
                Text("‹").foregroundStyle(.secondary)
                Text(git.paneView.title).fontWeight(.semibold)
                Spacer(minLength: 0)
            }
            .font(PaneStyle.chromeFont(size: PaneText.fontSize))
            .padding(.horizontal, PaneText.inset)
            .frame(height: PaneText.lineHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Back to Changes")
        .accessibilityLabel("\(git.paneView.title), back to changes")
    }
}

/// A fetch, pull or push in progress: what git is doing, a bar when it
/// reports a percentage, and Cancel, which stops git.
private struct RemoteProgressLine: View {
    let git: GitStore
    let operation: GitStore.RemoteOperation

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(operation.command.progressTitle + "…")
                if let fraction = operation.progress?.fraction {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                } else {
                    Spacer(minLength: 0)
                    ProgressView().controlSize(.mini)
                }
                Button { git.cancelRemote() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Cancel \(operation.command.title)")
            }
            Text(operation.progress?.phase ?? (operation.lastLine.isEmpty ? "Connecting…" : operation.lastLine))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(PaneStyle.chromeFont(size: 11))
        .padding(.horizontal, PaneText.inset)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// `Branch: main 2 ahead ▾`: the checked-out branch and how it stands
/// against its upstream as of the last fetch. A click opens a menu of the
/// branches to switch to.
private struct BranchLine: View {
    let git: GitStore

    /// "2 ahead", and "1 behind" when there is something to pull.
    private var standing: String? {
        guard let branch = git.status?.branch else { return nil }
        if branch.isUnborn { return "no commits yet" }
        guard let ahead = branch.ahead else { return nil }
        let behind = branch.behind ?? 0
        return "\(ahead) ahead" + (behind > 0 ? ", \(behind) behind" : "")
    }

    var body: some View {
        PaneField(label: "Branch") {
            StatusMenuButton(sections: { GitPopups.switchSections(git) },
                             prepare: { await git.loadBranches() },
                             dropsDown: true) {
                HStack(spacing: 8) {
                    Text(git.head?.displayName ?? "—")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let standing {
                        Text(standing)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    PaneCaret()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(git.status?.branch.upstream.map { "Switch branch. Tracks \($0)" } ?? "Switch branch")
            if git.isBusy || git.isSyncing { ProgressView().controlSize(.mini) }
        }
    }
}

// MARK: - Commit popup

/// The commit message's popup (ADR 0040), in the status bar popups' look
/// like the Plan popup: the page has no room for a form, and a message is
/// only needed once something is staged. Closing it keeps the message.
@MainActor
enum CommitPopup {
    static let id = "git-commit"
    static let size = NSSize(width: 560, height: 210)

    /// Opens or closes the popup to match `GitStore.isCommitPromptPresented`.
    static func update(shown: Bool, git: GitStore) {
        guard shown else {
            StatusMenuPopup.dismiss(id: id)
            return
        }
        guard let window = git.window else {
            git.isCommitPromptPresented = false
            return
        }
        StatusMenuPopup.present(id: id, in: window, size: size,
                                onClose: { git.isCommitPromptPresented = false }) {
            CommitBox(git: git)
        }
    }
}

/// The commit message (a summary line and an optional body), Amend and
/// Commit. The summary counts to 50 characters and turns orange past it;
/// the body shows a guide at column 72, git's conventions. Commit
/// (Command-Return) needs a summary and staged changes, or Amend.
private struct CommitBox: View {
    @Bindable var git: GitStore
    @FocusState private var summaryFocused: Bool

    private static let font = PaneStyle.chromeNSFont(size: 11.5)
    private static let characterWidth = ("0" as NSString).size(withAttributes: [.font: font]).width

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(git.amend ? "Amend Commit" : "Commit")
                Spacer(minLength: 0)
                Text("\(git.stagedCount) staged").foregroundStyle(.secondary)
            }
            .frame(height: 22)
            HStack(spacing: 6) {
                TextField(git.amend ? "Amend message" : "Message (⌘↩ to commit)", text: $git.commitSummary)
                    .textFieldStyle(.plain)
                    .focused($summaryFocused)
                    .onSubmit { Task { await git.commit() } }
                let count = git.commitSummary.count
                Text("\(count)/50")
                    .monospacedDigit()
                    .foregroundStyle(count > 50 ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(.tertiary))
                    .help("Summaries read best at 50 characters or fewer.")
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(PaneStyle.separator))

            ZStack(alignment: .topLeading) {
                TextEditor(text: $git.commitBody)
                    .scrollContentBackground(.hidden)
                    .frame(height: 66)
                if git.commitBody.isEmpty {
                    Text("Description (optional)")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                // Column 72: body lines should wrap before it.
                PaneStyle.divider
                    .frame(width: 1, height: 66)
                    .offset(x: 5 + 72 * Self.characterWidth)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
            .clipped()
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(PaneStyle.separator))

            HStack {
                Toggle("Amend", isOn: Binding(get: { git.amend }, set: { git.setAmend($0) }))
                    .toggleStyle(.checkbox)
                    .help("Replace the last commit, loading its message.")
                Spacer()
                Button("Cancel") { git.isCommitPromptPresented = false }
                    .buttonStyle(PopupButtonStyle())
                Button(git.amend ? "Amend Commit" : "Commit") { Task { await git.commit() } }
                    .buttonStyle(PopupButtonStyle(isProminent: true))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!git.canCommit)
                    .help(commitHelp)
            }
            .controlSize(.small)
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(10)
        .onAppear { DispatchQueue.main.async { summaryFocused = true } }
    }

    private var commitHelp: String {
        if git.conflictCount > 0 { return "Resolve the merge conflicts first." }
        if git.commitSummary.trimmingCharacters(in: .whitespaces).isEmpty { return "Type a message first." }
        if git.stagedCount == 0 && !git.amend { return "Stage changes first." }
        return "Commit the staged changes (⌘↩)"
    }
}

// MARK: - Page

/// A row of the page the keyboard can be on.
private enum GitPageRow: Identifiable {
    case change(GitChange)
    case commit(GitCommit)
    /// A file the open commit changed.
    case file(GitCommitDetail.ChangedFile, GitCommit)

    var id: String {
        switch self {
        case .change(let change): change.id
        case .commit(let commit): Self.id(of: commit)
        case .file(let file, let commit): Self.id(of: file, in: commit)
        }
    }

    static func id(of commit: GitCommit) -> String { "commit:" + commit.hash }
    static func id(of file: GitCommitDetail.ChangedFile, in commit: GitCommit) -> String {
        "file:" + commit.hash + ":" + file.id
    }
}

/// The pane's page (ADR 0040): Staged Changes, Changes (untracked files
/// among them) and Recent Commits, as bulleted lists in one scroll, with
/// Merge Conflicts above them when there are any.
///
/// Clicking a file shows its diff in the editor area. Clicking a commit
/// opens it: the files it changed are listed under it, its detail shows in
/// the editor area, and a click on one of the files shows that file's
/// diff. The open commit is the one in the editor area, so closing either
/// closes both.
///
/// The page takes Vim's keys: `j` and `k` (or the arrows) move, showing
/// the diff of the file they reach, Return opens, `s` stages, `u`
/// unstages, Space flips between them, Delete discards and `c` commits.
private struct GitPage: View {
    let git: GitStore
    @FocusState private var focused: Bool
    /// The commit or commit's file the keyboard is on. Changes have their
    /// own selection in the store, since several can be selected.
    @State private var cursor: String?
    /// Where the keyboard last was, to go on from there when its row went
    /// away (a file that was staged is a new row in another list).
    @State private var lastIndex = 0

    var body: some View {
        let changes = git.orderedChanges
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if git.status != nil {
                        if git.conflictCount > 0 {
                            section("Merge Conflicts", of: [.conflicts], all: changes) { EmptyView() }
                        }
                        section("Staged Changes", of: [.staged], all: changes) {
                            if git.stagedCount > 0 {
                                HoverButton(symbol: "minus", help: "Unstage All Changes") {
                                    Task { await git.unstageAll() }
                                }
                                HoverButton(symbol: "checkmark", help: "Commit… (c)") { git.promptCommit() }
                            }
                        }
                        section("Changes", of: [.unstaged, .untracked], all: changes) {
                            if git.unstagedCount > 0 {
                                HoverButton(symbol: "arrow.uturn.backward", help: "Discard All Changes…") {
                                    git.confirmDiscardAll()
                                }
                                HoverButton(symbol: "plus", help: "Stage All Changes") { Task { await git.stageAll() } }
                            }
                        }
                        recentCommits
                    }
                }
                .padding(.bottom, 8)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            // Showing the pane (Command-2) puts the keyboard in the page,
            // and so does a click in it.
            .onAppear { focused = true }
            .onChange(of: git.pageFocusRequest) { focused = true }
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onKeyPress(phases: [.down, .repeat]) { handle($0, proxy) }
        }
        .font(PaneStyle.chromeFont(size: PaneText.fontSize))
        .onChange(of: git.selection) {
            guard let change = currentSelection else { return }
            cursor = nil
            lastIndex = git.orderedChanges.firstIndex(of: change) ?? lastIndex
        }
        .task(id: git.status?.branch) { await git.loadRecentCommits() }
    }

    // MARK: Lists

    /// A heading with its count, the files of `sections`, and a blank line.
    @ViewBuilder private func section(_ title: String, of sections: [GitChange.Section], all: [GitChange],
                                      @ViewBuilder buttons: @escaping () -> some View) -> some View {
        let changes = sections.flatMap { git.changes[$0] ?? [] }
        PageHeading(title: title, count: changes.count, buttons: buttons)
        ForEach(changes) { change in
            ChangeRow(git: git, change: change, rows: all)
                .id(change.id)
        }
        Color.clear.frame(height: PaneText.lineHeight)
    }

    @ViewBuilder private var recentCommits: some View {
        PageHeading(title: "Recent Commits", count: nil) {
            HoverButton(symbol: "ellipsis", help: "Show History") { git.showHistory() }
        }
        ForEach(git.recentCommits) { commit in
            let id = GitPageRow.id(of: commit)
            let model = git.commitDetail.flatMap { $0.commit.hash == commit.hash ? $0 : nil }
            CommitRow(git: git, commit: commit, isOpen: model != nil, isSelected: cursor == id) {
                select(.commit(commit))
                git.toggleCommit(commit)
            }
            .id(id)
            if let model { files(of: model, commit) }
        }
    }

    /// The files the open commit changed, under it.
    @ViewBuilder private func files(of model: CommitDetailModel, _ commit: GitCommit) -> some View {
        if let files = model.detail?.files {
            ForEach(files) { file in
                let id = GitPageRow.id(of: file, in: commit)
                CommitFileRow(file: file, isSelected: cursor == id) {
                    select(.file(file, commit))
                    git.openDiff(file, in: commit)
                }
                .id(id)
            }
            if files.isEmpty { note("No files changed.") }
        } else if model.error != nil {
            note("The commit couldn’t be read.")
        } else {
            note("Loading…")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.tertiary)
            .padding(.leading, CommitFileRow.leading)
            .frame(height: PaneText.lineHeight)
    }

    // MARK: Keyboard

    /// Every row in order, as shown.
    private var rows: [GitPageRow] {
        var rows = git.orderedChanges.map(GitPageRow.change)
        for commit in git.recentCommits {
            rows.append(.commit(commit))
            if let model = git.commitDetail, model.commit.hash == commit.hash {
                rows += (model.detail?.files ?? []).map { GitPageRow.file($0, commit) }
            }
        }
        return rows
    }

    private var currentSelection: GitChange? {
        git.orderedChanges.first { git.selection.contains($0.id) }
    }

    /// The change the keyboard is on, if it isn't on a commit.
    private var currentChange: GitChange? { cursor == nil ? currentSelection : nil }

    /// The page's keys. Ones held with Command, Control or Option belong
    /// to the menus.
    private func handle(_ press: KeyPress, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        if let mode = PowerMenu.mode(for: press.characters) {
            git.openPowerMenu(mode)
            return .handled
        }
        switch press.key {
        case "j", .downArrow: return move(1, proxy)
        case "k", .upArrow: return move(-1, proxy)
        case .return, "o": return openCurrent()
        case .space: return act(on: { _ in true }) { await git.toggleStaged($0) }
        case "s": return act(on: { !$0.isStaged }) { await git.stage($0) }
        case "u": return act(on: \.isStaged) { await git.unstage($0) }
        case "c":
            git.promptCommit()
            return .handled
        case .delete, .deleteForward:
            guard let change = currentChange else { return .ignored }
            git.confirmDiscard(git.targets(for: change))
            return .handled
        default: return .ignored
        }
    }

    /// Puts the keyboard on `row`, without opening it.
    private func select(_ row: GitPageRow) {
        if case .change(let change) = row {
            git.selection = [change.id]
            git.selectionAnchor = change.id
            cursor = nil
        } else {
            git.selection = []
            cursor = row.id
        }
    }

    /// Moves by one row. A file's diff shows at once; a commit waits for
    /// Return, or moving past it would open and close it.
    private func move(_ step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let rows = rows
        guard !rows.isEmpty else { return .ignored }
        let current = cursor ?? currentChange?.id
        let index = rows.firstIndex { $0.id == current }
        let next = min(max(index.map { $0 + step } ?? lastIndex, 0), rows.count - 1)
        let row = rows[next]
        lastIndex = next
        select(row)
        if case .commit = row {} else { open(row) }
        proxy.scrollTo(row.id)
        return .handled
    }

    private func openCurrent() -> KeyPress.Result {
        let current = cursor ?? currentChange?.id
        guard let row = rows.first(where: { $0.id == current }) else { return .ignored }
        open(row)
        return .handled
    }

    private func open(_ row: GitPageRow) {
        switch row {
        case .change(let change): git.openDiff(change)
        case .commit(let commit): git.toggleCommit(commit)
        case .file(let file, let commit): git.openDiff(file, in: commit)
        }
    }

    /// Runs `work` on the selected changes that `applies` accepts.
    private func act(on applies: (GitChange) -> Bool,
                     _ work: @escaping ([GitChange]) async -> Void) -> KeyPress.Result {
        guard let change = currentChange else { return .ignored }
        let targets = git.targets(for: change).filter(applies)
        guard !targets.isEmpty else { return .handled }
        // Staged files join the list above, which pushes the next one down.
        lastIndex += targets.count(where: { !$0.isStaged })
        Task { await work(targets) }
        return .handled
    }
}

/// A list's title and count, `Staged Changes (2)`, with buttons for the
/// whole list on hover.
private struct PageHeading<Buttons: View>: View {
    let title: String
    let count: Int?
    @ViewBuilder let buttons: () -> Buttons
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(title).fontWeight(.semibold)
            if let count { Text("(\(count))").foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            if hovering { buttons() }
        }
        .lineLimit(1)
        .padding(.horizontal, PaneText.inset)
        .frame(height: PaneText.lineHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityAddTraits(.isHeader)
    }
}

/// The background of a row in the page: the selection's rounded wash, or
/// the lighter one under the pointer.
private struct PageRowBackground: View {
    let isSelected: Bool
    let isHovered: Bool

    var body: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 4).fill(PaneStyle.selectedTab).padding(.horizontal, 4)
        } else if isHovered {
            PaneStyle.hover
        }
    }
}

/// A recent commit, `• 3c176bf: Set the side pane…`, its hash in the
/// accent colour as in `git log --oneline`. The bullet becomes a caret
/// while the commit is open.
private struct CommitRow: View {
    let git: GitStore
    let commit: GitCommit
    let isOpen: Bool
    let isSelected: Bool
    let toggle: () -> Void
    @State private var hovering = false

    private var subject: String { commit.subject.isEmpty ? "(no message)" : commit.subject }

    var body: some View {
        HStack(spacing: 6) {
            Text(isOpen ? "▾" : "•")
                .foregroundStyle(.tertiary)
                .frame(width: 8)
            Text("\(Text(commit.shortHash).foregroundStyle(PaneStyle.accent)): \(subject)")
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PaneText.inset)
        .frame(height: PaneText.lineHeight)
        .background { PageRowBackground(isSelected: isSelected, isHovered: hovering) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: toggle)
        .help("\(subject)\n\(commit.authorName), \(GitPopups.relative(commit.date))")
        .popupContextMenu {
            [
                StatusMenuSection(items: [
                    StatusMenuItem(title: "Show Commit") { git.openCommit(commit) },
                    StatusMenuItem(title: "Copy Hash") { git.copyHash(commit) },
                ]),
                StatusMenuSection(items: [
                    StatusMenuItem(title: "New Branch from Here…") {
                        git.newBranch(from: commit.hash, label: commit.shortHash)
                    },
                    StatusMenuItem(title: "Show History") { git.showHistory() },
                ]),
            ]
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Commit \(commit.shortHash), \(subject)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { toggle() }
    }
}

/// A file the open commit changed, indented under it: its name, folder and
/// status letter, as in the lists of changes. A click shows its diff.
private struct CommitFileRow: View {
    /// Under the commit's hash, past its bullet.
    static let leading = PaneText.inset + 8 + 6

    let file: GitCommitDetail.ChangedFile
    let isSelected: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let path = file.path as NSString
        HStack(spacing: 6) {
            Text(path.lastPathComponent)
                .lineLimit(1)
                .strikethrough(file.status == .deleted)
            if !path.deletingLastPathComponent.isEmpty {
                Text(path.deletingLastPathComponent)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            StatusLetter(status: file.status, help: file.status.label)
        }
        .padding(.leading, Self.leading)
        .padding(.trailing, PaneText.inset)
        .frame(height: PaneText.lineHeight)
        .background { PageRowBackground(isSelected: isSelected, isHovered: hovering) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(file.path), \(file.status.label)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { open() }
    }
}

/// A file's status letter at the right edge of its row, in its colour.
private struct StatusLetter: View {
    let status: GitFileStatus
    let help: String

    var body: some View {
        Text(status.letter)
            .font(PaneStyle.chromeFont(size: 11, weight: .semibold))
            .foregroundStyle(GitStyle.swiftUIColor(for: status))
            .frame(width: 12)
            .help(help)
    }
}

/// One changed file: a bullet, its name and folder, its status letter at
/// the right edge, and on hover Open File, Discard and Stage (or Unstage).
/// Command-click and Shift-click select more, double-click opens the file.
private struct ChangeRow: View {
    let git: GitStore
    let change: GitChange
    /// Every change in order, for Shift-click ranges.
    let rows: [GitChange]
    @State private var hovering = false

    private var isSelected: Bool { git.selection.contains(change.id) }

    var body: some View {
        HStack(spacing: 6) {
            Text("•")
                .foregroundStyle(.tertiary)
                .frame(width: 8)
            Text(change.name)
                .lineLimit(1)
                .strikethrough(change.status == .deleted)
            if !change.folder.isEmpty {
                Text(change.folder)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if hovering { hoverButtons }
            StatusLetter(status: change.status, help: change.status.label + (change.isStaged ? " (staged)" : ""))
        }
        .padding(.horizontal, PaneText.inset)
        .frame(height: PaneText.lineHeight)
        .background { PageRowBackground(isSelected: isSelected, isHovered: hovering) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(TapGesture(count: 2).onEnded { git.open(change) })
        .simultaneousGesture(TapGesture().modifiers(.command).onEnded { toggleSelection() })
        .simultaneousGesture(TapGesture().modifiers(.shift).onEnded { extendSelection() })
        .simultaneousGesture(TapGesture().onEnded {
            let flags = NSEvent.modifierFlags
            guard !flags.contains(.command), !flags.contains(.shift) else { return }
            git.selection = [change.id]
            git.selectionAnchor = change.id
            git.openDiff(change)
        })
        .popupContextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(change.name), \(change.status.label)\(change.isStaged ? ", staged" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var hoverButtons: some View {
        if change.status != .deleted {
            HoverButton(symbol: "doc", help: "Open File") { git.open(change) }
        }
        if !change.isStaged && change.section != .conflicts {
            HoverButton(symbol: "arrow.uturn.backward", help: change.isUntracked ? "Move to Trash…" : "Discard Changes…") {
                git.confirmDiscard(git.targets(for: change))
            }
        }
        if change.isStaged {
            HoverButton(symbol: "minus", help: "Unstage") { Task { await git.unstage(git.targets(for: change)) } }
        } else {
            HoverButton(symbol: "plus", help: change.section == .conflicts ? "Mark Resolved (Stage)" : "Stage") {
                Task { await git.stage(git.targets(for: change)) }
            }
        }
    }

    /// The row's right-click popup: staging for the row (or the selection
    /// it is part of), then opening it.
    private var menu: [StatusMenuSection] {
        let targets = git.targets(for: change)
        let suffix = targets.count > 1 ? " \(targets.count) Files" : ""
        var staging: [StatusMenuItem] = []
        if targets.contains(where: { !$0.isStaged }) {
            staging.append(StatusMenuItem(title: "Stage" + suffix) { Task { await git.stage(targets) } })
        }
        if targets.contains(where: \.isStaged) {
            staging.append(StatusMenuItem(title: "Unstage" + suffix) { Task { await git.unstage(targets) } })
        }
        if targets.contains(where: { !$0.isStaged && $0.section != .conflicts }) {
            staging.append(StatusMenuItem(title: "Discard Changes" + suffix + "…", isDestructive: true) {
                git.confirmDiscard(targets)
            })
        }
        return [
            StatusMenuSection(items: staging),
            StatusMenuSection(items: [
                StatusMenuItem(title: "Open Diff") { git.openDiff(change) },
                StatusMenuItem(title: "Open File", isEnabled: change.status != .deleted) { git.open(change) },
                StatusMenuItem(title: "Reveal in Finder") { git.reveal(change) },
            ]),
        ].filter { !$0.items.isEmpty }
    }

    private func toggleSelection() {
        if git.selection.contains(change.id) { git.selection.remove(change.id) } else { git.selection.insert(change.id) }
        git.selectionAnchor = change.id
    }

    private func extendSelection() {
        guard let anchor = git.selectionAnchor, let from = rows.firstIndex(where: { $0.id == anchor }),
              let to = rows.firstIndex(where: { $0.id == change.id }) else {
            toggleSelection()
            return
        }
        git.selection = Set(rows[min(from, to)...max(from, to)].map(\.id))
    }
}

/// A small borderless icon button shown on hover.
private struct HoverButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Prompts

/// The New Branch dialog, attached to the project window so the branch
/// popup, the pane's menu, the History view and the Branches view can all
/// open it. The name is checked as it is typed; Create switches to the new
/// branch, which starts at `HEAD` (keeping local changes) or at the commit
/// or branch it was opened from.
struct GitPrompts: ViewModifier {
    let git: GitStore
    @State private var name = ""

    func body(content: Content) -> some View {
        let problem = GitBranch.problem(withName: name.trimmingCharacters(in: .whitespaces), existing: git.branches)
        let start = git.newBranchStart
        content.alert(start.map { "New Branch from \($0.label)" } ?? "New Branch",
                      isPresented: Binding(get: { git.isCreatingBranch }, set: { git.isCreatingBranch = $0 })) {
            TextField("Branch name", text: $name)
            Button("Create and Switch") {
                let branch = name
                name = ""
                Task { await git.createBranch(branch, at: start?.ref) }
            }
            .disabled(problem != nil)
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            if !name.isEmpty, let problem {
                Text(problem)
            } else if let start {
                Text("Creates a branch at \(start.label) and switches to it.")
            } else {
                Text("Creates a branch at \(git.head?.displayName ?? "HEAD") and switches to it. Local changes come along.")
            }
        }
    }
}
