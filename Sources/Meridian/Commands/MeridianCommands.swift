import AppKit
import MeridianCore
import MeridianEditor
import SwiftUI

/// Every action in the app, defined once (see `MeridianAction`), plus the
/// menu bar built from them.
///
/// Shortcuts were checked against system-wide macOS shortcuts and against
/// what the embedded terminal needs: the terminal gets every Control and
/// Option combination (Control-C, Option-B…) and Command-K (clear), so app
/// shortcuts use Command, with Option or Shift added where needed. See the
/// README's shortcut table.
@MainActor
enum MeridianCommands {
    // MARK: File

    static let openFolder = MeridianAction("file.open", "Open Folder…", systemImage: "folder",
                                           shortcut: .init("o")) { $0.app.showOpenPanel(replacing: $0.project?.ref) }
    static let save = MeridianAction(
        "file.save", "Save", shortcut: .init("s"),
        isEnabled: { $0.project?.editor.selected?.content == .text }
    ) { $0.project?.editor.saveSelected() }
    static let saveAs = MeridianAction(
        "file.saveAs", "Save As…", shortcut: .init("s", modifiers: [.command, .shift]),
        isEnabled: { $0.project?.editor.selected?.content == .text }
    ) { $0.project?.editor.saveSelectedAs() }
    static let saveAll = MeridianAction(
        "file.saveAll", "Save All", shortcut: .init("s", modifiers: [.command, .option]),
        isEnabled: { $0.project?.editor.hasUnsavedChanges == true }
    ) { $0.project?.editor.saveAll() }
    static let revert = MeridianAction(
        "file.revert", "Revert to Saved",
        isEnabled: { $0.project?.editor.selected?.isDirty == true }
    ) { $0.project?.editor.revertSelected() }
    /// Closes the selected tab, or the window when there is none (and in
    /// windows without tabs: Settings, Welcome).
    static let closeTab = MeridianAction("file.closeTab", "Close Tab", shortcut: .init("w")) { context in
        if let terminal = context.project?.terminal, terminal.hasFocus, let session = terminal.selected {
            terminal.requestClose(session)
            return
        }
        guard let editor = context.project?.editor, let buffer = editor.selected else {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        editor.requestClose(buffer)
    }
    /// Replacing the save group drops SwiftUI's Close item; this brings it
    /// back on Shift-Command-W, since Command-W closes the tab.
    static let closeWindow = MeridianAction("file.closeWindow", "Close Window",
                                            shortcut: .init("w", modifiers: [.command, .shift])) { _ in
        NSApp.keyWindow?.performClose(nil)
    }
    /// New File and New Folder go in the Files tree's selected folder (or
    /// the selected file's folder, or the root). Command-N is free: the
    /// File menu replaces New Window, which makes no sense without a folder.
    static let newFile = MeridianAction(
        "file.newFile", "New File…", systemImage: "doc.badge.plus", shortcut: .init("n"),
        isEnabled: { $0.project != nil }
    ) { context in
        context.project?.show(.files)
        context.project?.files.requestNewFile()
    }
    static let newFolder = MeridianAction(
        "file.newFolder", "New Folder…", systemImage: "folder.badge.plus",
        shortcut: .init("n", modifiers: [.command, .shift]),
        isEnabled: { $0.project != nil }
    ) { context in
        context.project?.show(.files)
        context.project?.files.requestNewFolder()
    }
    static let renameFile = MeridianAction(
        "file.rename", "Rename…", shortcut: .init("r"),
        isEnabled: { $0.project?.files.selection?.isEmpty == false }
    ) { context in
        context.project?.show(.files)
        context.project?.files.requestRename()
    }
    /// No menu shortcut: Command-Delete belongs to the editor (delete to
    /// line start) and the terminal; the Files tree handles it itself.
    static let trashFile = MeridianAction(
        "file.trash", "Move to Trash…",
        isEnabled: { $0.project?.files.selection?.isEmpty == false }
    ) { context in
        context.project?.show(.files)
        context.project?.files.requestTrash()
    }
    static let reopenClosedTab = MeridianAction(
        "file.reopenTab", "Reopen Closed Tab", shortcut: .init("t", modifiers: [.command, .shift]),
        isEnabled: { $0.project?.editor.canReopenClosed == true }
    ) { $0.project?.editor.reopenClosed() }
    static let reloadConfig = MeridianAction(
        "file.reloadConfig", "Reload Project Configuration",
        isEnabled: { $0.project != nil }
    ) { $0.project?.reloadConfig() }
    static let revealInFinder = MeridianAction(
        "file.reveal", "Reveal in Finder", systemImage: "folder",
        isEnabled: { $0.project != nil }
    ) { context in
        guard let project = context.project else { return }
        NSWorkspace.shared.activateFileViewerSelecting([project.ref.url])
    }
    static let copyPath = MeridianAction(
        "file.copyPath", "Copy Path", systemImage: "doc.on.doc",
        isEnabled: { $0.project != nil }
    ) { context in
        guard let project = context.project else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(project.ref.path, forType: .string)
    }

    // MARK: Edit

    /// Sent down the responder chain, so they act on whichever editor has
    /// focus (and do nothing elsewhere, like the file tree).
    static let toggleComment = editorAction("edit.toggleComment", "Toggle Comment", shortcut: .init("/"),
                                            #selector(CodeTextView.toggleLineComment(_:)))
    static let shiftRight = editorAction("edit.shiftRight", "Shift Right", shortcut: .init("]"),
                                         #selector(CodeTextView.indentLines(_:)))
    static let shiftLeft = editorAction("edit.shiftLeft", "Shift Left", shortcut: .init("["),
                                        #selector(CodeTextView.outdentLines(_:)))

    /// Edit › Find: Command-F opens the title bar's search field on Text
    /// (ADR 0027), which replaces the native find bar; Option-Command-F
    /// opens it with the replace row too. Find Next and Previous still step
    /// through the selected editor with `NSTextFinder`, which reads the
    /// find pasteboard the Text search fills.
    static let find: [MeridianAction] = [
        findText,
        searchAndReplace,
        findAction("edit.findNext", "Find Next", .init("g"), .nextMatch),
        findAction("edit.findPrevious", "Find Previous", .init("g", modifiers: [.command, .shift]), .previousMatch),
        findAction("edit.useSelection", "Use Selection for Find", .init("e"), .setSearchString),
    ]

    private static func findAction(_ id: String, _ title: String, _ shortcut: KeyboardShortcut,
                                   _ action: NSTextFinder.Action) -> MeridianAction {
        MeridianAction(id, title, shortcut: shortcut,
                       isEnabled: { $0.project?.editor.selected?.content == .text }) { context in
            context.project?.editor.performFind(action)
        }
    }

    private static func editorAction(_ id: String, _ title: String, shortcut: KeyboardShortcut, _ selector: Selector) -> MeridianAction {
        MeridianAction(id, title, shortcut: shortcut,
                       isEnabled: { $0.project?.editor.selected?.content == .text }) { _ in
            NSApp.sendAction(selector, to: nil, from: nil)
        }
    }

    // MARK: View

    /// The side pane's modes, Command-1…3 in mode order. Choosing the mode
    /// that is showing hides it. The status bar has no mode icons (ADR
    /// 0015): the Git branch opens its pane, and the pane's title row
    /// switches to Files and, as its own tab, OpenTofu (ADR 0016).
    static let sidebarModes: [MeridianAction] = ProjectState.SidebarMode.allCases.enumerated().map { index, mode in
        var action = MeridianAction(
            "view.mode.\(mode.rawValue)", mode.title,
            systemImage: mode.systemImage,
            shortcut: .init(KeyEquivalent(Character(String(index + 1)))),
            isChecked: { $0.project?.state.sidebarMode == mode },
            isEnabled: { $0.project != nil }
        ) { $0.project?.toggle(mode) }
        action.glyph = mode.glyph
        return action
    }
    /// The whole side pane, whatever it shows; the panel button (drawn
    /// like Claude Code's, `ModeGlyph.panelRight`) at the top right of the
    /// pane, or of the title bar while it is hidden.
    static let togglePane: MeridianAction = {
        var action = MeridianAction(
            "view.sidePane",
            title: { ($0.project?.isSidePaneVisible ?? true) ? "Hide Side Pane" : "Show Side Pane" },
            systemImage: "sidebar.right",
            shortcut: .init("s", modifiers: [.command, .control]),
            isEnabled: { $0.project != nil }
        ) { $0.project?.togglePane() }
        action.glyph = .panelRight
        return action
    }()
    static let toggleTerminalPane = MeridianAction(
        "view.terminalPane",
        title: { ($0.project?.state.terminalVisible ?? false) ? "Hide Terminal" : "Show Terminal" },
        systemImage: "apple.terminal",
        shortcut: .init("j"),
        isEnabled: { $0.project != nil }
    ) { $0.project?.toggleTerminalPane() }
    /// Dotfiles always show; files git ignores are hidden until this is on.
    static let showIgnoredFiles = MeridianAction(
        "view.ignoredFiles",
        title: { $0.project?.state.showIgnored == true ? "Hide Ignored Files" : "Show Ignored Files" },
        isEnabled: { $0.project != nil }
    ) { $0.project?.state.showIgnored.toggle() }
    /// The command palette (ADR 0032) on Commands (`>`): Shift-Command-P,
    /// as in VS Code. Free in macOS without a Page Setup, and the terminal
    /// leaves Command combinations to the app.
    static let commandPalette = MeridianAction(
        "view.commandPalette", "Command Palette",
        systemImage: "chevron.left",
        shortcut: .init("p", modifiers: [.command, .shift]),
        isEnabled: { $0.project != nil }
    ) { $0.project?.files.openSearch(.commands) }
    /// The palette on Files (`/`): Command-P, as Quick Open in VS Code
    /// (Meridian has no Print).
    static let searchFiles = MeridianAction(
        "view.searchFiles", "Search Files",
        systemImage: "magnifyingglass",
        shortcut: .init("p"),
        isEnabled: { $0.project != nil }
    ) { $0.project?.files.openSearch(.files) }
    /// The palette searching text (no prefix): Shift-Command-F, as in VS Code.
    static let searchText = MeridianAction(
        "view.searchText", "Search Text in Files",
        systemImage: "text.magnifyingglass",
        shortcut: .init("f", modifiers: [.command, .shift]),
        isEnabled: { $0.project != nil }
    ) { $0.project?.files.openSearch(.text) }
    /// The caret button at the right of the title bar: opens the palette
    /// as it was left (empty after a close, so it lists the prefixes). A
    /// plain left caret (`chevron.left`) in place of the magnifying glass,
    /// since the field now runs commands as well as searching (ADR 0032).
    static let search = MeridianAction(
        "view.search", "Command Palette",
        systemImage: "chevron.left",
        isEnabled: { $0.project != nil }
    ) { $0.project?.files.openSearch(nil) }
    /// Edit › Find › Find (Command-F): the palette searching text, whatever
    /// mode it was in, as Find is for text (ADR 0027).
    static let findText = MeridianAction(
        "edit.find", "Find",
        systemImage: "text.magnifyingglass",
        shortcut: .init("f"),
        isEnabled: { $0.project != nil }
    ) { $0.project?.files.openSearch(.text) }
    /// Edit › Find › Search and Replace (Option-Command-F): the field on
    /// Text with its replace row open (ADR 0027).
    static let searchAndReplace = MeridianAction(
        "view.searchAndReplace", "Search and Replace",
        systemImage: "arrow.2.squarepath",
        shortcut: .init("f", modifiers: [.command, .option]),
        isEnabled: { $0.project != nil }
    ) { $0.project?.files.openReplace() }
    static let wrapLines = MeridianAction(
        "view.wrapLines", "Wrap Lines",
        isChecked: { $0.app.settings.wrapLines }
    ) { $0.app.settings.wrapLines.toggle() }
    static let showLineNumbers = MeridianAction(
        "view.lineNumbers", "Show Line Numbers",
        isChecked: { $0.app.settings.showLineNumbers }
    ) { $0.app.settings.showLineNumbers.toggle() }
    /// The selected folder in the tree (a file's own folder), or the project.
    static let openInTerminalHere = MeridianAction(
        "view.terminalHere", "Open in Terminal Here", systemImage: "apple.terminal",
        isEnabled: { $0.project != nil }
    ) { context in
        guard let project = context.project else { return }
        project.openTerminal(at: project.files.selection)
    }
    static let newTerminal = MeridianAction(
        "view.newTerminal", "New Terminal Tab", systemImage: "plus", shortcut: .init("t"),
        isEnabled: { $0.project != nil }
    ) { $0.project?.terminal.newShell() }
    /// Control-` as in VS Code. It never reaches the terminal (where it
    /// would send NUL, which Control-Space also sends).
    static let toggleTerminal = MeridianAction(
        "view.toggleTerminal", "Toggle Terminal", shortcut: .init("`", modifiers: [.control]),
        isEnabled: { $0.project != nil }
    ) { $0.project?.toggleTerminalFocus() }
    /// Command-K, as in Terminal.app; acts on the focused terminal only.
    static let clearTerminal = MeridianAction(
        "view.clearTerminal", "Clear Terminal", shortcut: .init("k"),
        isEnabled: { $0.project?.terminal.selected != nil }
    ) { _ in
        NSApp.sendAction(#selector(TerminalSessionView.clearScrollback(_:)), to: nil, from: nil)
    }

    // MARK: Go

    static let goToLine = MeridianAction(
        "go.line", "Go to Line…", shortcut: .init("l"),
        isEnabled: { $0.project?.editor.selected?.content == .text }
    ) { $0.project?.editor.showGoToLine() }
    /// Shift-Command-O, as Xcode's Open Quickly and VS Code's Go to Symbol
    /// in Editor; neither macOS nor the terminal uses it.
    static let goToKey = MeridianAction(
        "go.key", "Go to Key…", shortcut: .init("o", modifiers: [.command, .shift]),
        isEnabled: { context in
            guard let buffer = context.project?.editor.selected else { return false }
            return buffer.dataFormat != nil && buffer.content == .text && !buffer.isInspecting
        }
    ) { $0.project?.showKeyFinder() }
    static let nextProblem = MeridianAction(
        "go.nextProblem", "Next Problem", shortcut: .init("'"),
        isEnabled: { $0.project.map { !$0.problems.isEmpty } ?? false }
    ) { context in
        guard let project = context.project else { return }
        project.editor.goToProblem(1, in: project.problems) { project.open($0, line: $1, column: $2) }
    }
    static let previousProblem = MeridianAction(
        "go.previousProblem", "Previous Problem", shortcut: .init("'", modifiers: [.command, .shift]),
        isEnabled: { $0.project.map { !$0.problems.isEmpty } ?? false }
    ) { context in
        guard let project = context.project else { return }
        project.editor.goToProblem(-1, in: project.problems) { project.open($0, line: $1, column: $2) }
    }
    /// In the diff view: the next or previous run of changed lines.
    static let nextChange = MeridianAction(
        "go.nextChange", "Next Change", shortcut: .init(.downArrow, modifiers: [.command, .option]),
        isEnabled: { $0.project?.git.diff != nil }
    ) { $0.project?.git.diff?.step(1) }
    static let previousChange = MeridianAction(
        "go.previousChange", "Previous Change", shortcut: .init(.upArrow, modifiers: [.command, .option]),
        isEnabled: { $0.project?.git.diff != nil }
    ) { $0.project?.git.diff?.step(-1) }

    // MARK: Format

    /// Checks the YAML or JSON file now and opens the Problems popup.
    /// For an OpenTofu file, `tofu validate` of its root (Phase 11).
    static let validateFile = MeridianAction(
        "format.validate", "Validate",
        isEnabled: { context in
            guard let project = context.project, let buffer = project.editor.selected, buffer.content == .text
            else { return false }
            return buffer.dataFormat != nil
                || ProjectModel.isTofuFile(buffer.url) && project.tofu.root(containing: buffer.url) != nil
        }
    ) { $0.project?.validateSelected() }
    /// Shift-Command-I: JSON pretty-printed, YAML re-indented, at the
    /// tab's indentation. Not used by macOS or the terminal.
    static let formatDocument = formatAction("format.document", .format,
                                             shortcut: .init("i", modifiers: [.command, .shift]))
    static let minifyJSON = formatAction("format.minify", .minify)
    static let reindentYAML = formatAction("format.reindent", .reindent)
    /// Folding is Phase 04's remaining work; these show where it goes.
    static let foldAll = MeridianAction("format.foldAll", "Fold All", phase: 4)
    static let unfoldAll = MeridianAction("format.unfoldAll", "Unfold All", phase: 4)
    /// The JSON inspector in place of the editor, for any JSON tab.
    static let inspectJSON = MeridianAction(
        "format.inspect", "Inspect JSON",
        isChecked: { $0.project?.editor.selected?.isInspecting == true },
        isEnabled: { $0.project?.editor.selected.map { $0.dataFormat == .json && $0.content == .text } ?? false }
    ) { $0.project?.editor.selected?.toggleInspecting() }

    private static func formatAction(_ id: String, _ command: EditorStore.FormatCommand,
                                     shortcut: KeyboardShortcut? = nil) -> MeridianAction {
        MeridianAction(id, command.title, shortcut: shortcut,
                       isEnabled: { $0.project?.editor.canRun(command) == true }) { context in
            context.project?.editor.run(command)
        }
    }

    // MARK: Git

    /// Shows the Git pane and focuses the commit message.
    static let commit = MeridianAction(
        "git.commit", "Commit…", shortcut: .init("c", modifiers: [.command, .option]),
        isEnabled: { $0.project?.git.isRepository == true }
    ) { $0.project?.git.focusCommitMessage() }
    static let stageAll = MeridianAction(
        "git.stageAll", "Stage All Changes",
        isEnabled: { ($0.project?.git.unstagedCount ?? 0) > 0 }
    ) { context in Task { await context.project?.git.stageAll() } }
    static let unstageAll = MeridianAction(
        "git.unstageAll", "Unstage All Changes",
        isEnabled: { ($0.project?.git.stagedCount ?? 0) > 0 }
    ) { context in Task { await context.project?.git.unstageAll() } }
    /// Asks for a typed confirmation first (ARCHITECTURE §3, Confirmations).
    static let discardAll = MeridianAction(
        "git.discardAll", "Discard All Changes…",
        isEnabled: { ($0.project?.git.unstagedCount ?? 0) > 0 }
    ) { $0.project?.git.confirmDiscardAll() }
    // Fetch, Pull and Push run in the background with their progress in
    // the Git pane, and can be cancelled there (ADR 0025).
    static let fetch = MeridianAction(
        "git.fetch", "Fetch",
        isEnabled: { $0.project?.git.isRepository == true && $0.project?.git.isSyncing == false }
    ) { $0.project?.git.fetch() }
    static let pull = MeridianAction(
        "git.pull", "Pull", shortcut: .init("x", modifiers: [.command, .option]),
        isEnabled: { if case .tracking = $0.project?.git.sync { $0.project?.git.isSyncing == false } else { false } }
    ) { $0.project?.git.pull() }
    static let push = MeridianAction(
        "git.push", "Push",
        isEnabled: { $0.project?.git.sync != nil && $0.project?.git.isSyncing == false }
    ) { $0.project?.git.push() }
    static let cancelRemote = MeridianAction(
        "git.cancelRemote", "Cancel Fetch, Pull or Push",
        isEnabled: { $0.project?.git.isSyncing == true }
    ) { $0.project?.git.cancelRemote() }
    /// Opens the status bar's branch popup, which lists the branches.
    static let switchBranch = MeridianAction(
        "git.switchBranch", "Switch Branch…", systemImage: "arrow.triangle.branch",
        isEnabled: { $0.project?.git.isRepository == true }
    ) { context in
        guard let git = context.project?.git else { return }
        Task { @MainActor in
            await git.loadBranches()
            StatusMenuPopup.toggle(from: git.branchAnchor.view, sections: GitPopups.branchSections(git))
        }
    }
    static let newBranch = MeridianAction(
        "git.newBranch", "New Branch…",
        isEnabled: { $0.project?.git.status.map { !$0.branch.isUnborn } ?? false }
    ) { $0.project?.git.isCreatingBranch = true }
    static let showHistory = MeridianAction(
        "git.history", "Show History",
        isEnabled: { $0.project?.git.status.map { !$0.branch.isUnborn } ?? false }
    ) { $0.project?.git.showHistory() }
    /// The History view filtered to the file in the editor; also in the
    /// editor's own context menu.
    static let showFileHistory = MeridianAction(
        "git.fileHistory", "Show File History",
        isEnabled: { $0.project?.git.isRepository == true && $0.project?.editor.selected != nil }
    ) { context in
        guard let project = context.project, let buffer = project.editor.selected else { return }
        project.git.showHistory(of: buffer.url)
    }
    static let showBranches = MeridianAction(
        "git.branches", "Show Branches",
        isEnabled: { $0.project?.git.isRepository == true }
    ) { $0.project?.git.showBranches() }

    // MARK: Tofu

    /// Reads the shown root's state again (`tofu show -json`), replacing
    /// the cached copy for its workspace.
    static let refreshState = MeridianAction(
        "tofu.refreshState", "Reload State",
        systemImage: "arrow.clockwise",
        isEnabled: { $0.project?.tofu.selectedRoot != nil && $0.project?.tofu.isLoadingCurrent == false }
    ) { context in
        guard let tofu = context.project?.tofu, let root = tofu.selectedRoot else { return }
        tofu.loadState(root, force: true)
    }
    static let newWorkspace = MeridianAction(
        "tofu.newWorkspace", "New Workspace…",
        isEnabled: { $0.project?.tofu.selectedRoot != nil }
    ) { context in
        guard let tofu = context.project?.tofu, let root = tofu.selectedRoot else { return }
        tofu.promptNewWorkspace(in: root)
    }
    /// `tofu init` in a terminal tab, after asking (ARCHITECTURE §3).
    static let runInit = MeridianAction(
        "tofu.init", "Run tofu init…",
        isEnabled: { $0.project?.tofu.selectedRoot != nil }
    ) { context in
        guard let tofu = context.project?.tofu, let root = tofu.selectedRoot else { return }
        tofu.confirmInit(root)
    }
    /// The palette on OpenTofu (`%`), where text that isn't a tofu command
    /// searches the state (ADR 0028, 0032), in OpenTofu projects.
    static let searchState = MeridianAction(
        "view.searchState", "Search OpenTofu State",
        systemImage: "cube",
        isEnabled: { $0.project?.tofu.hasConfiguration == true }
    ) { $0.project?.files.openSearch(.tofu) }
    /// `tofu validate` of the shown root; its problems open in the
    /// Problems popup and mark the editor (Phase 11). Format › Validate
    /// does the same for the file in the editor.
    static let validate = MeridianAction(
        "tofu.validate", title: { context in
            context.project?.tofu.selectedRoot.map { "Validate \($0.displayName)" } ?? "Validate"
        },
        isEnabled: { context in
            guard let tofu = context.project?.tofu, let root = tofu.selectedRoot else { return false }
            return !tofu.validating.contains(root.path)
        }
    ) { context in
        guard let tofu = context.project?.tofu, let root = tofu.selectedRoot else { return }
        tofu.validate(root)
    }
    /// Previews `tofu fmt` in the editor area, with Apply Formatting.
    static let format = MeridianAction(
        "tofu.fmt", "Format…",
        isEnabled: { $0.project?.tofu.selectedRoot != nil }
    ) { context in
        guard let tofu = context.project?.tofu, let root = tofu.selectedRoot else { return }
        tofu.previewFormatting(root)
    }
    /// The Plan sheet for the shown root (ADR 0029). There is no apply.
    static let plan = MeridianAction(
        "tofu.plan", "Plan…",
        isEnabled: { $0.project?.tofu.selectedRoot != nil }
    ) { $0.project?.tofu.beginPlan() }
    static let cancelPlan = MeridianAction(
        "tofu.cancelPlan", "Cancel Plan",
        isEnabled: { $0.project?.tofu.planSession?.isRunning == true }
    ) { $0.project?.tofu.planSession?.cancel() }
    static let showPlan = MeridianAction(
        "tofu.showPlan", "Show Last Plan",
        isEnabled: { $0.project?.tofu.planSession.map { $0.phase != .configuring } ?? false }
    ) { $0.project?.tofu.showPlanSession() }

    // MARK: AWS

    /// Defined for Phase 09, which decides where they go: since ADR 0017
    /// there is no AWS pane or menu to list them.
    static let switchProfile = MeridianAction("aws.profile", "Switch Profile…", systemImage: "cloud",
                                              shortcut: .init("a", modifiers: [.command, .option]), phase: 9)
    static let verifyIdentity = MeridianAction("aws.verify", "Verify Identity", phase: 9)
    static let ssoLogin = MeridianAction("aws.ssoLogin", "Log In with SSO…", phase: 9)

    /// Each feature mode's actions, `nil` marking a divider, for its pane's
    /// context menu: the pane is where the feature lives (ADR 0006), and
    /// the menu bar has no Git or Tofu menu (ADR 0017).
    static func actions(for mode: ProjectState.SidebarMode) -> [MeridianAction?] {
        switch mode {
        case .files:
            []
        case .git:
            [commit, nil, stageAll, unstageAll, discardAll, nil, fetch, pull, push, cancelRemote, nil,
             switchBranch, newBranch, showBranches, nil, showHistory, showFileHistory]
        case .tofu:
            [refreshState, newWorkspace, runInit, nil, validate, format, nil, plan, showPlan, cancelPlan]
        }
    }

    // MARK: Window and Help

    static let previousTab = MeridianAction(
        "window.previousTab", "Show Previous Tab", shortcut: .init("[", modifiers: [.command, .shift]),
        isEnabled: { $0.project != nil }
    ) { context in
        guard let project = context.project else { return }
        if project.terminal.hasFocus { project.terminal.selectAdjacent(-1) } else { project.editor.selectAdjacent(-1) }
    }
    static let nextTab = MeridianAction(
        "window.nextTab", "Show Next Tab", shortcut: .init("]", modifiers: [.command, .shift]),
        isEnabled: { $0.project != nil }
    ) { context in
        guard let project = context.project else { return }
        if project.terminal.hasFocus { project.terminal.selectAdjacent(1) } else { project.editor.selectAdjacent(1) }
    }
    static let welcome = MeridianAction("window.welcome", "Welcome to Meridian",
                                        shortcut: .init("1", modifiers: [.command, .shift])) { $0.app.showWelcome() }
    static let help = MeridianAction("help.help", "Meridian Help", phase: 13)

    // MARK: Palette

    /// What the command palette's `>` mode lists (ADR 0032): every action
    /// that acts on the window or app by itself. Left out are the ones that
    /// open the palette, and Edit's editor commands, which act on the first
    /// responder (the palette's own field while it is open).
    static var paletteActions: [MeridianAction] {
        [newFile, newFolder, renameFile, trashFile, openFolder, save, saveAs, saveAll, revert, closeTab,
         reopenClosedTab, revealInFinder, copyPath, reloadConfig]
            + sidebarModes
            + [togglePane, toggleTerminalPane, toggleTerminal, newTerminal, openInTerminalHere,
               showIgnoredFiles, wrapLines, showLineNumbers, searchAndReplace,
               goToLine, goToKey, nextProblem, previousProblem, nextChange, previousChange,
               validateFile, formatDocument, minifyJSON, reindentYAML, inspectJSON,
               commit, stageAll, unstageAll, discardAll, fetch, pull, push, cancelRemote,
               switchBranch, newBranch, showHistory, showFileHistory, showBranches,
               refreshState, newWorkspace, runInit, validate, format, plan, cancelPlan, showPlan,
               previousTab, nextTab, welcome]
    }

    /// What `~` lists: the settings that have an action (ADR 0032).
    /// Settings has no searchable model yet; Open Settings covers the rest.
    static var paletteSettings: [MeridianAction] {
        [wrapLines, showLineNumbers, showIgnoredFiles]
    }

    // MARK: Debug

    static let postTestNotification = MeridianAction("debug.notification", "Post Test Notification") { _ in
        Task { await SmokeTest.postNotification() }
    }
    static let runGitVersion = MeridianAction("debug.gitVersion", "Run git --version") { $0.app.runExecCheck() }
}

// MARK: - Menu bar

/// The menu bar: File, Edit, View, Format, Go, Window, Help, plus Debug, all built
/// from `MeridianCommands`. Git, OpenTofu and AWS have no menus of their
/// own (ADR 0017): their actions live in their panes. Split into groups because a
/// `Commands` body takes at most ten parts.
///
/// It also lends its `openWindow` to `AppModel`. SwiftUI builds the menu bar
/// at launch whether or not a window is presented, so this is the one source
/// of `openWindow` a launch by a `meridian://` URL is sure to have.
struct MeridianMenus: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // Registering opens waiting folders, which changes observed state;
        // do it after the menu bar is built, not while it is.
        let _ = Task { @MainActor [app, openWindow] in app.registerMenu(openWindow: openWindow) }
        StandardMenus(app: app)
        FeatureMenus(app: app)
    }
}

/// File, Edit, View, Window and Help: the system menus, extended.
private struct StandardMenus: Commands {
    let app: AppModel
    @FocusedValue(\.project) private var project

    var body: some Commands {
        let context = ActionContext(app: app, project: project)

        // File. Replaces New Window: a project window without a folder makes no sense.
        CommandGroup(replacing: .newItem) {
            ActionMenuItem(MeridianCommands.newFile, context)
            ActionMenuItem(MeridianCommands.newFolder, context)
            Divider()
            ActionMenuItem(MeridianCommands.openFolder, context)
            Menu("Open Recent") {
                ForEach(app.recents.paths, id: \.self) { path in
                    Button(ProjectRef.abbreviate(path)) { app.open(path: path, replacing: project?.ref) }
                }
                Divider()
                Button("Clear Menu") { app.clearRecents() }
                    .disabled(app.recents.paths.isEmpty)
            }
            Divider()
            ActionMenuItem(MeridianCommands.renameFile, context)
            ActionMenuItem(MeridianCommands.trashFile, context)
        }
        CommandGroup(replacing: .saveItem) {
            ActionMenuItem(MeridianCommands.closeTab, context)
            ActionMenuItem(MeridianCommands.closeWindow, context)
            ActionMenuItem(MeridianCommands.reopenClosedTab, context)
            Divider()
            ActionMenuItem(MeridianCommands.save, context)
            ActionMenuItem(MeridianCommands.saveAs, context)
            ActionMenuItem(MeridianCommands.saveAll, context)
            ActionMenuItem(MeridianCommands.revert, context)
            Divider()
            ActionMenuItem(MeridianCommands.revealInFinder, context)
            ActionMenuItem(MeridianCommands.copyPath, context)
            ActionMenuItem(MeridianCommands.reloadConfig, context)
        }

        // Edit: the system's items, plus editor commands.
        CommandGroup(after: .textEditing) {
            Divider()
            Menu("Find") {
                ForEach(MeridianCommands.find) { ActionMenuItem($0, context) }
            }
            Divider()
            ActionMenuItem(MeridianCommands.toggleComment, context)
            ActionMenuItem(MeridianCommands.shiftRight, context)
            ActionMenuItem(MeridianCommands.shiftLeft, context)
        }

        // View: modes and panes, above the system's toolbar items. The side pane
        // toggle is ours: the window lays out its own panes, so the system's
        // Show Sidebar (`SidebarCommands`) would find no split view to act on.
        CommandGroup(before: .sidebar) {
            ForEach(MeridianCommands.sidebarModes) { ActionMenuItem($0, context) }
            Divider()
            ActionMenuItem(MeridianCommands.togglePane, context)
            ActionMenuItem(MeridianCommands.toggleTerminalPane, context)
            ActionMenuItem(MeridianCommands.toggleTerminal, context)
            ActionMenuItem(MeridianCommands.newTerminal, context)
            ActionMenuItem(MeridianCommands.clearTerminal, context)
            Divider()
            ActionMenuItem(MeridianCommands.commandPalette, context)
            ActionMenuItem(MeridianCommands.searchFiles, context)
            ActionMenuItem(MeridianCommands.searchText, context)
            ActionMenuItem(MeridianCommands.searchState, context)
            ActionMenuItem(MeridianCommands.showIgnoredFiles, context)
            Divider()
            ActionMenuItem(MeridianCommands.wrapLines, context)
            ActionMenuItem(MeridianCommands.showLineNumbers, context)
            Divider()
        }
        ToolbarCommands()

        CommandGroup(before: .windowList) {
            ActionMenuItem(MeridianCommands.previousTab, context)
            ActionMenuItem(MeridianCommands.nextTab, context)
            Divider()
            ActionMenuItem(MeridianCommands.welcome, context)
            Divider()
        }
        CommandGroup(replacing: .help) {
            ActionMenuItem(MeridianCommands.help, context)
        }
    }
}

/// Format, Go and Debug: Meridian's own menus.
private struct FeatureMenus: Commands {
    let app: AppModel
    @FocusedValue(\.project) private var project

    var body: some Commands {
        let context = ActionContext(app: app, project: project)

        // Format: the YAML and JSON tools (Phase 08). An editor menu, like
        // Edit, not a feature menu (ADR 0026).
        CommandMenu("Format") {
            ActionMenuItem(MeridianCommands.validateFile, context)
            Divider()
            ActionMenuItem(MeridianCommands.formatDocument, context)
            ActionMenuItem(MeridianCommands.minifyJSON, context)
            ActionMenuItem(MeridianCommands.reindentYAML, context)
            Divider()
            ActionMenuItem(MeridianCommands.foldAll, context)
            ActionMenuItem(MeridianCommands.unfoldAll, context)
            Divider()
            ActionMenuItem(MeridianCommands.inspectJSON, context)
        }

        CommandMenu("Go") {
            ActionMenuItem(MeridianCommands.goToLine, context)
            ActionMenuItem(MeridianCommands.goToKey, context)
            Divider()
            ActionMenuItem(MeridianCommands.nextProblem, context)
            ActionMenuItem(MeridianCommands.previousProblem, context)
            Divider()
            ActionMenuItem(MeridianCommands.nextChange, context)
            ActionMenuItem(MeridianCommands.previousChange, context)
        }

        CommandMenu("Debug") {
            ActionMenuItem(MeridianCommands.postTestNotification, context)
            ActionMenuItem(MeridianCommands.runGitVersion, context)
        }
    }
}

// MARK: - Sidebar mode presentation

extension ProjectState.SidebarMode {
    /// The mode's name in menus and the switcher's tooltips.
    var title: String {
        switch self {
        case .files: "Files"
        case .git: "Git"
        case .tofu: "Tofu"
        }
    }

    /// The bold title at the top of the side pane while the mode shows.
    var paneTitle: String {
        switch self {
        case .files: "Explorer"
        case .git: "Source Control"
        case .tofu: "OpenTofu"
        }
    }

    /// The SF Symbol for the mode, used where a drawn `glyph` can't go
    /// (`ContentUnavailableView`).
    var systemImage: String {
        switch self {
        case .files: "folder"
        case .git: "arrow.triangle.branch"
        case .tofu: "cube"
        }
    }

    /// The drawn icon in the mode switcher, for modes whose tool's own mark
    /// has no SF Symbol: VS Code's source-control icon and OpenTofu's cube.
    var glyph: ModeGlyph? {
        switch self {
        case .git: .git
        case .tofu: .tofu
        case .files: nil
        }
    }

    /// The tool the mode needs, if any.
    var tool: Tool? {
        switch self {
        case .files: nil
        case .git: .git
        case .tofu: .tofu
        }
    }

    /// The phase that fills the mode in.
    var phase: Int {
        switch self {
        case .files: 2
        case .git: 6
        case .tofu: 10
        }
    }
}
