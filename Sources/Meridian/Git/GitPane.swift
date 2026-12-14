import AppKit
import MeridianCore
import MeridianGit
import SwiftUI

/// The side pane's Source Control mode (Phase 06): the branch line, the
/// commit box and the Changes view, as in VS Code. Before that it checks
/// that git is installed and that the project is in a repository, offering
/// to create one if not. The pane's context menu lists every Git action
/// (ADR 0017: there is no Git menu).
struct GitPane: View {
    let project: ProjectModel
    let app: AppModel

    private var git: GitStore { project.git }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contextMenu {
                ActionMenuItems(MeridianCommands.actions(for: .git), ActionContext(app: app, project: project))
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
                GitChangesView(git: git)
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

// MARK: - Changes

/// The branch line, the last failure (if any), the commit box, and the
/// changed files by section: Merge Conflicts, Staged Changes, Changes and
/// Untracked.
private struct GitChangesView: View {
    let git: GitStore

    var body: some View {
        VStack(spacing: 0) {
            BranchLine(git: git)
            if let error = git.lastError {
                HStack(alignment: .top) {
                    CommandFailureView(error: error)
                    Spacer(minLength: 0)
                    Button { git.lastError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Dismiss")
                }
                .padding(10)
                .background(.red.opacity(0.06))
            }
            CommitBox(git: git)
            Hairline(color: PaneStyle.divider)
            ChangesList(git: git)
        }
    }
}

/// The branch at the top of the pane with how it stands against its
/// upstream (no toolbar items, ADR 0006). A click opens the status bar's
/// branch popup, the one place to switch or create branches.
private struct BranchLine: View {
    let git: GitStore

    var body: some View {
        Button {
            Task {
                await git.loadBranches()
                StatusMenuPopup.toggle(from: git.branchAnchor.view, sections: GitPopups.branchSections(git))
            }
        } label: {
            HStack(spacing: 6) {
                ModeGlyph.git.icon(size: 11).foregroundStyle(.secondary)
                Text(git.head?.displayName ?? "—")
                    .lineLimit(1)
                if let branch = git.status?.branch {
                    if let upstream = branch.upstream {
                        if let ahead = branch.ahead, let behind = branch.behind {
                            Text("↑\(ahead) ↓\(behind)").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Text(upstream).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    } else if branch.isUnborn {
                        Text("no commits yet").foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
                if git.isBusy || git.isSyncing { ProgressView().controlSize(.mini) }
            }
            .font(PaneStyle.chromeFont(size: 11.5))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Branches, sync and new branch")
    }
}

// MARK: - Commit box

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
                    .frame(height: 54)
                if git.commitBody.isEmpty {
                    Text("Description (optional)")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                // Column 72: body lines should wrap before it.
                PaneStyle.divider
                    .frame(width: 1, height: 54)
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
                Button(git.amend ? "Amend Commit" : "Commit") { Task { await git.commit() } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!git.canCommit)
                    .help(commitHelp)
            }
            .controlSize(.small)
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(10)
        .onChange(of: git.commitFocusRequest) { summaryFocused = true }
    }

    private var commitHelp: String {
        if git.conflictCount > 0 { return "Resolve the merge conflicts first." }
        if git.commitSummary.trimmingCharacters(in: .whitespaces).isEmpty { return "Type a message first." }
        if git.stagedCount == 0 && !git.amend { return "Stage changes first." }
        return "Commit the staged changes (⌘↩)"
    }
}

// MARK: - Changes list

/// The changed files by section. Click selects and shows the diff,
/// Command-click and Shift-click select more, double-click opens the
/// file. Hover buttons and the context menu stage, unstage, discard and
/// open. With the list focused, the arrows move, Space stages or
/// unstages, Return shows the diff and Delete discards, so the whole loop
/// works from the keyboard.
private struct ChangesList: View {
    let git: GitStore
    @FocusState private var focused: Bool

    var body: some View {
        let rows = git.orderedChanges
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(GitChange.Section.allCases, id: \.self) { section in
                        if let changes = git.changes[section], !changes.isEmpty {
                            Section {
                                ForEach(changes) { change in
                                    ChangeRow(git: git, change: change, rows: rows)
                                        .id(change.id)
                                }
                            } header: {
                                SectionHeader(git: git, section: section, count: changes.count)
                            }
                        }
                    }
                    if rows.isEmpty, git.status != nil {
                        Text("No changes.")
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                }
                .padding(.bottom, 8)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            // Showing the pane (Command-2) puts the keyboard in the list.
            .onAppear { focused = true }
            .onKeyPress(.downArrow) { move(1, rows: rows, proxy: proxy) }
            .onKeyPress(.upArrow) { move(-1, rows: rows, proxy: proxy) }
            .onKeyPress(.space) { act(rows) { await git.toggleStaged($0) } }
            .onKeyPress(.return) {
                guard let change = current(rows) else { return .ignored }
                git.openDiff(change)
                return .handled
            }
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                guard let change = current(rows) else { return .ignored }
                git.confirmDiscard(git.targets(for: change))
                return .handled
            }
        }
        .font(PaneStyle.chromeFont(size: 12))
    }

    private func current(_ rows: [GitChange]) -> GitChange? {
        rows.first { git.selection.contains($0.id) }
    }

    private func move(_ step: Int, rows: [GitChange], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let index = rows.firstIndex { git.selection.contains($0.id) }
        let next = index.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
        let change = rows[next]
        git.selection = [change.id]
        git.selectionAnchor = change.id
        git.openDiff(change)
        proxy.scrollTo(change.id)
        return .handled
    }

    private func act(_ rows: [GitChange], _ work: @escaping ([GitChange]) async -> Void) -> KeyPress.Result {
        guard let change = current(rows) else { return .ignored }
        let targets = git.targets(for: change)
        Task { await work(targets) }
        return .handled
    }
}

/// A section's title and count, with Stage All / Unstage All / Discard
/// All on hover.
private struct SectionHeader: View {
    let git: GitStore
    let section: GitChange.Section
    let count: Int
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(section.title.uppercased())
                .font(PaneStyle.chromeFont(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if hovering {
                switch section {
                case .staged:
                    HoverButton(symbol: "minus", help: "Unstage All Changes") { Task { await git.unstageAll() } }
                case .unstaged, .untracked:
                    HoverButton(symbol: "arrow.uturn.backward", help: "Discard All Changes…") { git.confirmDiscardAll() }
                    HoverButton(symbol: "plus", help: "Stage All Changes") { Task { await git.stageAll() } }
                case .conflicts:
                    EmptyView()
                }
            }
            Text("\(count)")
                .monospacedDigit()
                .font(PaneStyle.chromeFont(size: 10.5))
                .padding(.horizontal, 5)
                .background(Capsule().fill(PaneStyle.selectedTab))
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: 24)
        .background(PaneStyle.background)
        .onHover { hovering = $0 }
    }
}

/// One changed file: its status letter in its colour, its name and
/// folder, and on hover Open File, Discard and Stage (or Unstage).
private struct ChangeRow: View {
    let git: GitStore
    let change: GitChange
    /// Every row in order, for Shift-click ranges.
    let rows: [GitChange]
    @State private var hovering = false

    private var isSelected: Bool { git.selection.contains(change.id) }

    var body: some View {
        HStack(spacing: 6) {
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
            Text(change.status.letter)
                .font(PaneStyle.chromeFont(size: 11, weight: .semibold))
                .foregroundStyle(GitStyle.swiftUIColor(for: change.status))
                .frame(width: 12)
                .help(change.status.label + (change.isStaged ? " (staged)" : ""))
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(height: 22)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 4).fill(PaneStyle.selectedTab).padding(.horizontal, 4)
            } else if hovering {
                PaneStyle.hover
            }
        }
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
        .contextMenu { menu }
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

    @ViewBuilder private var menu: some View {
        let targets = git.targets(for: change)
        let suffix = targets.count > 1 ? " \(targets.count) Files" : ""
        if targets.contains(where: { !$0.isStaged }) {
            Button("Stage" + suffix) { Task { await git.stage(targets) } }
        }
        if targets.contains(where: \.isStaged) {
            Button("Unstage" + suffix) { Task { await git.unstage(targets) } }
        }
        if targets.contains(where: { !$0.isStaged && $0.section != .conflicts }) {
            Button("Discard Changes" + suffix + "…") { git.confirmDiscard(targets) }
        }
        Divider()
        Button("Open Diff") { git.openDiff(change) }
        Button("Open File") { git.open(change) }
            .disabled(change.status == .deleted)
        Button("Reveal in Finder") { git.reveal(change) }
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
/// popup and the pane's menu can both open it. The name is checked as it
/// is typed; Create switches to the new branch, keeping local changes.
struct GitPrompts: ViewModifier {
    let git: GitStore
    @State private var name = ""

    func body(content: Content) -> some View {
        let problem = GitBranch.problem(withName: name.trimmingCharacters(in: .whitespaces), existing: git.branches)
        content.alert("New Branch",
                      isPresented: Binding(get: { git.isCreatingBranch }, set: { git.isCreatingBranch = $0 })) {
            TextField("Branch name", text: $name)
            Button("Create and Switch") {
                let branch = name
                name = ""
                Task { await git.createBranch(branch) }
            }
            .disabled(problem != nil)
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text(name.isEmpty || problem == nil
                 ? "Creates a branch at \(git.head?.displayName ?? "HEAD") and switches to it. Local changes come along."
                 : problem ?? "")
        }
    }
}
