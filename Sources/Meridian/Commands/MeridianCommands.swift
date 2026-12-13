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
                                           shortcut: .init("o")) { $0.app.showOpenPanel() }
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
        "file.newFile", "New File…", shortcut: .init("n"),
        isEnabled: { $0.project != nil }
    ) { context in
        context.project?.show(.files)
        context.project?.files.requestNewFile()
    }
    static let newFolder = MeridianAction(
        "file.newFolder", "New Folder…", shortcut: .init("n", modifiers: [.command, .shift]),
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

    /// Edit › Find: the native find bar of the selected editor (which gets
    /// focus first, so Command-F works from the file tree too).
    static let find: [MeridianAction] = [
        findAction("edit.find", "Find…", .init("f"), .showFindInterface),
        findAction("edit.replace", "Find and Replace…", .init("f", modifiers: [.command, .option]), .showReplaceInterface),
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

    /// The side pane's modes, Command-1…4 in mode order, also the status
    /// bar's mode icons. Choosing the mode that is showing hides it.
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
    static let toggleSidebar = MeridianAction(
        "view.sidebar",
        title: { context in
            let state = context.project?.state
            let name = state?.sidebarMode.title ?? "Files"
            return (state?.sidebarVisible ?? true) ? "Hide \(name)" : "Show \(name)"
        },
        systemImage: "sidebar.right",
        shortcut: .init("s", modifiers: [.command, .control]),
        isEnabled: { $0.project != nil }
    ) { $0.project?.toggleSidebar() }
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
    /// Shift-Command-O, as Open Quickly in Xcode; Option-Command-F is Find
    /// and Replace in the editor.
    static let filterFiles = MeridianAction(
        "view.filterFiles", "Filter Files",
        systemImage: "magnifyingglass",
        shortcut: .init("o", modifiers: [.command, .shift]),
        isEnabled: { $0.project != nil }
    ) { context in
        guard let project = context.project else { return }
        project.show(.files)
        project.files.focusFilter()
    }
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
    static let goToKey = MeridianAction("go.key", "Go to Key…", phase: 8)
    static let nextProblem = MeridianAction("go.nextProblem", "Next Problem", shortcut: .init("'"), phase: 8)
    static let previousProblem = MeridianAction("go.previousProblem", "Previous Problem", shortcut: .init("'", modifiers: [.command, .shift]), phase: 8)

    // MARK: Git

    static let commit = MeridianAction("git.commit", "Commit…", shortcut: .init("c", modifiers: [.command, .option]), phase: 6)
    static let stageAll = MeridianAction("git.stageAll", "Stage All Changes", phase: 6)
    static let unstageAll = MeridianAction("git.unstageAll", "Unstage All Changes", phase: 6)
    static let discardAll = MeridianAction("git.discardAll", "Discard All Changes…", phase: 6)
    static let fetch = MeridianAction("git.fetch", "Fetch", phase: 7)
    static let pull = MeridianAction("git.pull", "Pull", shortcut: .init("x", modifiers: [.command, .option]), phase: 7)
    static let push = MeridianAction("git.push", "Push", phase: 7)
    static let switchBranch = MeridianAction("git.switchBranch", "Switch Branch…", systemImage: "arrow.triangle.branch", phase: 7)
    static let newBranch = MeridianAction("git.newBranch", "New Branch…", phase: 7)
    static let showHistory = MeridianAction("git.history", "Show History", phase: 7)

    // MARK: Tofu

    static let selectWorkspace = MeridianAction("tofu.workspace", "Select Workspace…", systemImage: "square.stack.3d.up", phase: 10)
    static let refreshState = MeridianAction("tofu.refreshState", "Reload State", phase: 10)
    static let validate = MeridianAction("tofu.validate", "Validate", shortcut: .init("v", modifiers: [.command, .option]), phase: 11)
    static let format = MeridianAction("tofu.fmt", "Format…", phase: 11)
    static let plan = MeridianAction("tofu.plan", "Plan…", shortcut: .init("p", modifiers: [.command, .option]), phase: 11)

    // MARK: AWS

    static let switchProfile = MeridianAction("aws.profile", "Switch Profile…", systemImage: "cloud",
                                              shortcut: .init("a", modifiers: [.command, .option]), phase: 9)
    static let verifyIdentity = MeridianAction("aws.verify", "Verify Identity", phase: 9)
    static let ssoLogin = MeridianAction("aws.ssoLogin", "Log In with SSO…", phase: 9)

    /// Each feature mode's actions, `nil` marking a divider: its menu-bar
    /// menu and its sidebar pane's context menu show the same list, since
    /// the pane is where the feature lives (ADR 0006).
    static func actions(for mode: ProjectState.SidebarMode) -> [MeridianAction?] {
        switch mode {
        case .files:
            []
        case .git:
            [commit, nil, stageAll, unstageAll, discardAll, nil, fetch, pull, push, nil,
             switchBranch, newBranch, showHistory]
        case .tofu:
            [selectWorkspace, refreshState, nil, validate, format, plan]
        case .aws:
            [switchProfile, verifyIdentity, ssoLogin]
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

    // MARK: Debug

    static let postTestNotification = MeridianAction("debug.notification", "Post Test Notification") { _ in
        Task { await SmokeTest.postNotification() }
    }
    static let runGitVersion = MeridianAction("debug.gitVersion", "Run git --version") { $0.app.runExecCheck() }
}

// MARK: - Menu bar

/// The menu bar: File, Edit, View, Go, Git, Tofu, AWS, Window, Help, plus
/// Debug, all built from `MeridianCommands`. Split into groups because a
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
                    Button(ProjectRef.abbreviate(path)) { app.open(path: path) }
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
            ActionMenuItem(MeridianCommands.toggleSidebar, context)
            ActionMenuItem(MeridianCommands.toggleTerminalPane, context)
            ActionMenuItem(MeridianCommands.toggleTerminal, context)
            ActionMenuItem(MeridianCommands.newTerminal, context)
            ActionMenuItem(MeridianCommands.clearTerminal, context)
            Divider()
            ActionMenuItem(MeridianCommands.filterFiles, context)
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

/// Go, Git, Tofu, AWS and Debug: Meridian's own menus.
private struct FeatureMenus: Commands {
    let app: AppModel
    @FocusedValue(\.project) private var project

    var body: some Commands {
        let context = ActionContext(app: app, project: project)

        CommandMenu("Go") {
            ActionMenuItem(MeridianCommands.goToLine, context)
            ActionMenuItem(MeridianCommands.goToKey, context)
            Divider()
            ActionMenuItem(MeridianCommands.nextProblem, context)
            ActionMenuItem(MeridianCommands.previousProblem, context)
        }

        CommandMenu("Git") { ActionMenuItems(MeridianCommands.actions(for: .git), context) }
        CommandMenu("Tofu") { ActionMenuItems(MeridianCommands.actions(for: .tofu), context) }
        CommandMenu("AWS") { ActionMenuItems(MeridianCommands.actions(for: .aws), context) }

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
        case .aws: "AWS"
        }
    }

    /// The bold title at the top of the side pane while the mode shows.
    var paneTitle: String {
        switch self {
        case .files: "Explorer"
        case .git: "Source Control"
        case .tofu: "OpenTofu"
        case .aws: "AWS"
        }
    }

    /// The SF Symbol for the mode, used where a drawn `glyph` can't go
    /// (`ContentUnavailableView`).
    var systemImage: String {
        switch self {
        case .files: "folder"
        case .git: "arrow.triangle.branch"
        case .tofu: "cube"
        case .aws: "cloud"
        }
    }

    /// The drawn icon in the mode switcher, for modes whose tool's own mark
    /// has no SF Symbol: VS Code's source-control icon and OpenTofu's cube.
    var glyph: ModeGlyph? {
        switch self {
        case .git: .git
        case .tofu: .tofu
        case .files, .aws: nil
        }
    }

    /// The tool the mode needs, if any.
    var tool: Tool? {
        switch self {
        case .files: nil
        case .git: .git
        case .tofu: .tofu
        case .aws: .aws
        }
    }

    /// The phase that fills the mode in.
    var phase: Int {
        switch self {
        case .files: 2
        case .git: 6
        case .tofu: 10
        case .aws: 9
        }
    }
}
