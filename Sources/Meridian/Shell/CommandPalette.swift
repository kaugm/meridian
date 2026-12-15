import AppKit
import MeridianCore
import MeridianGit
import MeridianTofu
import SwiftUI

/// One row in the command palette's list (ADR 0032): an action to run, a
/// completion that fills the field, or a note that explains why nothing
/// can run.
struct PaletteItem: Identifiable {
    /// What choosing the row does.
    enum Effect {
        /// Closes the palette, then runs.
        case run(@MainActor () -> Void)
        /// Replaces the field's text (an example, a prefix) and keeps the
        /// palette open.
        case complete(String)
        /// Nothing: the row only says something.
        case note
    }

    let id: String
    let title: String
    var detail: String?
    var systemImage: String?
    var glyph: ModeGlyph?
    /// A shortcut or prefix shown at the row's right.
    var trailing: String?
    /// Characters of `title` the query matched, for highlighting.
    var highlights: [Int] = []
    /// A toggle's state, shown as a checkmark.
    var isChecked = false
    let effect: Effect

    var isActionable: Bool {
        if case .note = effect { false } else { true }
    }
}

/// What the command palette offers for its text (ADR 0032), and what
/// Return does: the list of rows under the field for the command-like
/// modes, and the handlers that run them.
///
/// The palette is the title bar's search field (`SearchField`). The
/// searches (text with no prefix, `/` files, and `%` with a resource to
/// find in state) list their results in the Explorer, as before, so they
/// have no rows here; every other mode is a list of things to run.
@MainActor
enum CommandPalette {
    // MARK: Modes

    /// The mode's icon: the field's leading icon and the legend's.
    static func icon(for mode: PaletteMode) -> (systemImage: String?, glyph: ModeGlyph?) {
        switch mode {
        case .text: ("magnifyingglass", nil)
        case .commands: ("chevron.right", nil)
        case .git: (nil, .git)
        case .files: ("doc", nil)
        case .line: ("number", nil)
        case .terminal: ("apple.terminal", nil)
        case .settings: ("gearshape", nil)
        case .tofu: (nil, .tofu)
        }
    }

    /// The state search in `%` mode: the text when it isn't a tofu
    /// command, else nil.
    static func stateQuery(_ input: PaletteInput) -> String? {
        guard input.mode == .tofu, case .searchState(let query)? = TofuCommandLine(input.argument) else { return nil }
        return query
    }

    /// Whether the palette's results are in the Explorer (text, files and
    /// state searches with something to find).
    static func showsExplorerResults(_ input: PaletteInput) -> Bool {
        switch input.mode {
        case .text, .files: input.hasArgument
        case .tofu: stateQuery(input) != nil
        default: false
        }
    }

    // MARK: Rows

    /// The rows for `input`; empty when the results are in the Explorer.
    static func items(for input: PaletteInput, project: ProjectModel, app: AppModel,
                      openSettings: @escaping @MainActor () -> Void) -> [PaletteItem] {
        let context = ActionContext(app: app, project: project)
        switch input.mode {
        case .text: return input.argument.isEmpty ? legend(project) : []
        case .files: return []
        case .commands: return actions(MeridianCommands.paletteActions, matching: input.argument, context)
        case .settings: return settings(input.argument, context, openSettings: openSettings)
        case .git: return git(input.argument, project, context)
        case .line: return line(input.argument, project)
        case .terminal: return terminal(input.argument, project)
        case .tofu: return tofu(input.argument, project, context)
        }
    }

    /// The empty palette: one row per prefix, which fills it in. The
    /// OpenTofu row only shows in OpenTofu projects.
    private static func legend(_ project: ProjectModel) -> [PaletteItem] {
        PaletteMode.allCases.compactMap { mode in
            guard let prefix = mode.prefix else { return nil }
            if mode == .tofu && !project.tofu.hasConfiguration { return nil }
            let icon = icon(for: mode)
            return PaletteItem(id: "mode.\(mode.rawValue)", title: mode.title, detail: mode.placeholder,
                               systemImage: icon.systemImage, glyph: icon.glyph, trailing: String(prefix),
                               effect: .complete(String(prefix)))
        }
    }

    /// `>`: the enabled actions whose titles match, best first; all of
    /// them, in menu order, before anything is typed.
    private static func actions(_ actions: [MeridianAction], matching query: String,
                                _ context: ActionContext) -> [PaletteItem] {
        var scored: [(item: PaletteItem, score: Int, order: Int)] = []
        for (order, action) in actions.enumerated() where action.enabled(in: context) {
            let title = action.title(context)
            guard let match = PaletteMatch.match(query, in: title) else { continue }
            let item = PaletteItem(id: action.id, title: title, systemImage: action.systemImage,
                                   glyph: action.glyph, trailing: action.shortcutDescription,
                                   highlights: match.positions, isChecked: action.isChecked?(context) ?? false,
                                   effect: .run { action.perform(context) })
            scored.append((item, match.score, order))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return scored.map(\.item)
    }

    /// `~`: the settings that have actions, and the Settings window.
    private static func settings(_ query: String, _ context: ActionContext,
                                 openSettings: @escaping @MainActor () -> Void) -> [PaletteItem] {
        var items = actions(MeridianCommands.paletteSettings, matching: query, context)
        if let match = PaletteMatch.match(query, in: "Open Settings…") {
            items.append(PaletteItem(id: "settings.open", title: "Open Settings…", systemImage: "gearshape",
                                     trailing: "⌘,", highlights: match.positions, effect: .run(openSettings)))
        }
        if items.isEmpty {
            items.append(note("No matching setting", detail: "Open Settings (⌘,) for the rest"))
        }
        return items
    }

    // MARK: Git

    /// Typed-in examples for an empty `#`.
    private static let gitExamples: [(text: String, detail: String)] = [
        ("add .", "Stage all changes"),
        ("commit -m ", "Commit what is staged"),
        ("push", "Push the branch"),
        ("pull", "Pull into the branch"),
        ("fetch", "Fetch from the remotes"),
        ("status", "Run git status in a terminal"),
        ("log --oneline -20", "The last 20 commits, in a terminal"),
    ]

    /// `#`: what the typed git command will do, or examples.
    private static func git(_ text: String, _ project: ProjectModel, _ context: ActionContext) -> [PaletteItem] {
        let git = project.git
        guard git.isRepository else {
            return [note("Not a Git repository", detail: "Initialize one from Source Control")]
        }
        guard let command = GitCommandLine(text) else {
            return gitExamples.map { example in
                PaletteItem(id: "git.example.\(example.text)", title: example.text, detail: example.detail,
                            glyph: .git, effect: .complete("#" + example.text))
            }
        }
        /// The pane's own operation, when it can run now; else git in a terminal.
        func paneOrTerminal(_ action: MeridianAction, detail: String, fallback: [String]) -> PaletteItem {
            guard action.enabled(in: context) else { return gitTerminalItem(fallback, project) }
            return PaletteItem(id: action.id, title: action.title(context), detail: detail, glyph: .git,
                               effect: .run {
                                   project.show(.git)
                                   action.perform(context)
                               })
        }
        switch command {
        case .stageAll:
            let count = git.unstagedCount
            return [PaletteItem(id: "git.stageAll", title: "Stage All Changes",
                                detail: count == 0 ? "Nothing to stage" : "\(count) \(count == 1 ? "change" : "changes")",
                                glyph: .git, effect: .run {
                                    project.show(.git)
                                    Task { await git.stageAll() }
                                })]
        case .commit(let message):
            // The pane commits only what is staged, with Amend off; else
            // git says why in a terminal.
            guard git.stagedCount > 0, git.conflictCount == 0, !git.amend, !git.isBusy else {
                return [gitTerminalItem(["commit", "-m", message], project)]
            }
            let count = git.stagedCount
            return [PaletteItem(id: "git.commit", title: "Commit “\(message)”",
                                detail: "\(count) staged \(count == 1 ? "file" : "files")", glyph: .git,
                                effect: .run {
                                    project.show(.git)
                                    git.commitSummary = message
                                    git.commitBody = ""
                                    Task { await git.commit() }
                                })]
        case .fetch:
            return [paneOrTerminal(MeridianCommands.fetch, detail: "Progress in Source Control", fallback: ["fetch"])]
        case .pull:
            return [paneOrTerminal(MeridianCommands.pull, detail: "Progress in Source Control", fallback: ["pull"])]
        case .push:
            return [paneOrTerminal(MeridianCommands.push, detail: "Progress in Source Control", fallback: ["push"])]
        case .run(let arguments):
            return [gitTerminalItem(arguments, project)]
        }
    }

    /// `git arguments` in a new terminal tab; the pane reads the status
    /// again when it ends.
    private static func gitTerminalItem(_ arguments: [String], _ project: ProjectModel) -> PaletteItem {
        let command = ["git"] + arguments
        return PaletteItem(id: "git.run", title: shellText(command), detail: "Runs in a new terminal tab",
                           systemImage: "apple.terminal", effect: .run {
                               Task {
                                   _ = await project.terminal.runInteractive(command)
                                   project.git.scheduleRefresh()
                               }
                           })
    }

    // MARK: Line, terminal, OpenTofu

    /// `:`: the line (and column) in the selected tab.
    private static func line(_ text: String, _ project: ProjectModel) -> [PaletteItem] {
        guard let buffer = project.editor.selected, buffer.content == .text else {
            return [note("No file to go to", detail: "Open a file first")]
        }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            return [note("Type a line number, or line:column", detail: buffer.url.lastPathComponent)]
        }
        guard let position = LinePosition(text) else {
            return [note("Not a line number", detail: "Line, or line:column")]
        }
        let title = position.column.map { "Go to Line \(position.line), Column \($0)" } ?? "Go to Line \(position.line)"
        let input = position.column.map { "\(position.line):\($0)" } ?? "\(position.line)"
        return [PaletteItem(id: "line", title: title, detail: buffer.url.lastPathComponent, systemImage: "number",
                            effect: .run { project.editor.goTo(input) })]
    }

    /// `$`: the line typed into a shell tab, unless the guard refuses it.
    private static func terminal(_ text: String, _ project: ProjectModel) -> [PaletteItem] {
        let line = text.trimmingCharacters(in: .whitespaces)
        let target = project.terminal.idleShell.map { "In the terminal tab “\($0.title)”" } ?? "In a new terminal tab"
        guard !line.isEmpty else {
            return [note("Type a command to run in the terminal", detail: target)]
        }
        if let reason = CommandGuard.refusal(shellLine: line) {
            return [note("Meridian doesn’t type this", detail: reason)]
        }
        return [PaletteItem(id: "terminal.run", title: line, detail: target, systemImage: "apple.terminal",
                            effect: .run { _ = project.terminal.type(line) })]
    }

    /// Typed-in examples for an empty `%`.
    private static let tofuExamples: [(text: String, detail: String)] = [
        ("plan", "Open the Plan sheet"),
        ("validate", "Validate the root module"),
        ("fmt", "Preview tofu fmt"),
        ("init", "Run tofu init, after asking"),
        ("state list", "List the state, in a terminal"),
        ("output", "Show the outputs, in a terminal"),
        ("workspace list", "List workspaces, in a terminal"),
    ]

    /// `%`: the tofu command, or examples. A state search has no rows: its
    /// results are in the Explorer.
    private static func tofu(_ text: String, _ project: ProjectModel, _ context: ActionContext) -> [PaletteItem] {
        let tofu = project.tofu
        guard tofu.hasConfiguration else {
            return [note("No OpenTofu configuration here", detail: "No .tf or .tofu files in this project")]
        }
        guard let command = TofuCommandLine(text) else {
            return tofuExamples.map { example in
                PaletteItem(id: "tofu.example.\(example.text)", title: example.text, detail: example.detail,
                            glyph: .tofu, effect: .complete("%" + example.text))
            } + [note("Or a resource to find in the state", detail: "aws_vpc.main, aws_vpc, cidr_block=10.0.0.0/16")]
        }
        let root = tofu.selectedRoot
        /// One of the OpenTofu pane's actions for the shown root.
        func paneAction(_ action: MeridianAction) -> [PaletteItem] {
            guard action.enabled(in: context) else {
                return [note("No root module to run it in", detail: "Open the OpenTofu pane to pick one")]
            }
            return [PaletteItem(id: action.id, title: action.title(context), detail: root?.displayName, glyph: .tofu,
                                effect: .run { action.perform(context) })]
        }
        switch command {
        case .plan: return paneAction(MeridianCommands.plan)
        case .validate: return paneAction(MeridianCommands.validate)
        case .format: return paneAction(MeridianCommands.format)
        case .initialize: return paneAction(MeridianCommands.runInit)
        case .searchState: return []
        case .run(let arguments):
            let command = ["tofu"] + arguments
            if let reason = CommandGuard.refusal(command: command) {
                return [note("Meridian never runs this", detail: reason)]
            }
            let place = root.map { "in \($0.displayName)" } ?? "in the project folder"
            return [PaletteItem(id: "tofu.run", title: shellText(command), detail: "Runs in a new terminal tab \(place)",
                                systemImage: "apple.terminal", effect: .run { tofu.runInTerminal(arguments) })]
        }
    }

    // MARK: Return without a list

    /// Return in a mode whose results are in the Explorer: opens the first
    /// file (`/`) or state resource (`%`). Returns whether it did, so the
    /// palette closes.
    static func submitSearch(_ input: PaletteInput, project: ProjectModel) -> Bool {
        switch input.mode {
        case .files:
            guard let path = project.files.selection else { return false }
            if project.files.isDirectory(path) {
                project.files.focusTree()
                return false
            }
            project.open(path)
            return true
        case .tofu:
            guard let group = project.tofu.search?.groups.first(where: { !$0.matches.isEmpty }),
                  let state = group.state, let match = group.matches.first else { return false }
            project.tofu.showResource(state.resources[match.resource], in: group.root)
            return true
        default:
            return false
        }
    }

    // MARK: Helpers

    private static func note(_ title: String, detail: String? = nil) -> PaletteItem {
        PaletteItem(id: "note.\(title)", title: title, detail: detail, systemImage: "info.circle", effect: .note)
    }

    /// Words as a shell would need them typed: quoted when they hold
    /// spaces or quotes, for the rows' titles.
    static func shellText(_ words: [String]) -> String {
        words.map { word in
            guard word.isEmpty || word.contains(where: { $0.isWhitespace || "'\"\\$`".contains($0) }) else { return word }
            return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}
