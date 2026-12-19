import AppKit
import MeridianCore
import MeridianGit
import MeridianTofu
import SwiftUI

/// One row of the Power Menu (ADR 0041): an action to run, a thing a
/// search found, a completion that fills the line, or a note that explains
/// why nothing can run.
struct PaletteItem: Identifiable {
    /// What choosing the row does.
    enum Effect {
        /// Closes the menu, then runs.
        case run(@MainActor () -> Void)
        /// Replaces the line's text (an example, a prefix) and keeps the
        /// menu open.
        case complete(String)
        /// Replaces the matches on a line of a file.
        case replace(path: String, line: Int)
        /// Nothing: the row only says something.
        case note
    }

    /// The column before the title.
    struct Lead {
        let text: String
        let width: CGFloat
        var isAccented = false
    }

    let id: String
    let title: String
    var lead: Lead?
    var detail: String?
    /// A shortcut shown at the row's right.
    var trailing: String?
    /// Characters of `title` the query matched, for highlighting.
    var highlights: [Int] = []
    /// A line the text search found, drawn in place of `title`.
    var match: PaletteMatchLine?
    /// A toggle's state, shown as a checkmark.
    var isChecked = false
    /// Found by a search, so Return waits for the search to finish.
    var isResult = false
    /// What Return does, for the status line.
    var verb = "run"
    /// What Option-Return copies.
    var copy: String?
    /// Addresses and paths say most at their ends.
    var truncatesMiddle = false
    let effect: Effect

    var isActionable: Bool {
        if case .note = effect { false } else { true }
    }

    /// The title with the matched characters in the accent colour. Built
    /// when the row is drawn, as most of a long list never is.
    @MainActor var styledTitle: AttributedString {
        if let match { return match.styled }
        guard !highlights.isEmpty else { return AttributedString(title) }
        var text = AttributedString()
        let marked = Set(highlights)
        for (offset, character) in title.enumerated() {
            var piece = AttributedString(String(character))
            if marked.contains(offset) { piece.foregroundColor = PaneStyle.accent }
            text += piece
        }
        return text
    }
}

/// Rows under an optional heading.
struct PaletteSection: Identifiable {
    var title: String?
    let items: [PaletteItem]

    var id: String { title ?? items.first?.id ?? "" }
}

/// A line the text search found: its matches on the accent wash, or while
/// replacing struck through with what they become after them, as a diff
/// shows (ADR 0027).
struct PaletteMatchLine {
    /// What a replace would do to the line.
    struct Replacing {
        let expression: NSRegularExpression
        let template: String
    }

    let match: TextSearch.Match
    let replacing: Replacing?

    @MainActor var styled: AttributedString {
        guard let replacing else { return highlighted }
        var text = AttributedString()
        for segment in TextSearch.replacementPreview(of: match.preview, expression: replacing.expression,
                                                     template: replacing.template) {
            guard let replacement = segment.replacement else {
                text += AttributedString(segment.text)
                continue
            }
            var removed = AttributedString(segment.text)
            removed.strikethroughStyle = .single
            removed.backgroundColor = Color(nsColor: Ayu.vcsRemoved.color).opacity(0.25)
            text += removed
            if !replacement.isEmpty {
                var added = AttributedString(replacement)
                added.backgroundColor = Color(nsColor: Ayu.vcsAdded.color).opacity(0.25)
                text += added
            }
        }
        return text
    }

    @MainActor private var highlighted: AttributedString {
        var text = AttributedString(match.preview)
        let utf16 = match.preview.utf16
        for range in match.ranges {
            guard let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound, limitedBy: utf16.endIndex),
                  let upper = utf16.index(utf16.startIndex, offsetBy: range.upperBound, limitedBy: utf16.endIndex),
                  let start = AttributedString.Index(lower, within: text),
                  let end = AttributedString.Index(upper, within: text) else { continue }
            text[start..<end].backgroundColor = PaneStyle.accent.opacity(0.3)
        }
        return text
    }
}

/// What the Power Menu (`PowerMenu`, ADR 0041) offers for its text: the
/// rows for each mode (ADR 0032), what its searches look for, and what its
/// status line says.
@MainActor
enum CommandPalette {
    // MARK: Modes

    /// The mode's name on the status line.
    static func modeName(_ files: FilesStore) -> String {
        switch files.paletteMode {
        case .files: files.replacement == nil ? "Search" : "Replace"
        case .text: files.query.isEmpty ? "Power Menu" : PaletteMode.text.title
        case let mode: mode.title
        }
    }

    /// Whether Match Case and Regular Expression apply.
    static func hasTextOptions(_ input: PaletteInput) -> Bool {
        input.mode == .files || input.mode == .text
    }

    /// The state search in `%` mode, else nil.
    static func stateQuery(_ input: PaletteInput) -> String? {
        input.mode == .tofu ? TofuCommandLine(input.argument)?.stateQuery : nil
    }

    /// The commit search in `#` mode: the text as typed, unless it can only
    /// be a command (`add .`, `commit -m …`, anything with an option).
    static func commitQuery(_ input: PaletteInput) -> String? {
        guard input.mode == .git, let command = GitCommandLine(input.argument) else { return nil }
        let text = input.argument.trimmingCharacters(in: .whitespaces)
        if text == "git" || text.hasPrefix("git ") { return nil }
        switch command {
        case .stageAll, .commit: return nil
        case .run(let words) where words.contains(where: { $0.hasPrefix("-") }): return nil
        case .run, .fetch, .pull, .push: return text
        }
    }

    /// Whether the rows on show are still an earlier text's.
    static func isPending(_ input: PaletteInput, project: ProjectModel) -> Bool {
        switch input.mode {
        case .findFile, .files, .text: return project.files.isSearchPending
        case .git: return commitQuery(input).map { $0 != project.git.commitSearch?.query } ?? false
        case .tofu: return stateQuery(input).map { $0 != project.tofu.search?.query } ?? false
        default: return false
        }
    }

    /// What was found, for the status line.
    static func status(_ input: PaletteInput, project: ProjectModel) -> String? {
        let files = project.files
        switch input.mode {
        case .findFile:
            if files.isIndexing { return "searching…" }
            let count = files.nameMatches.count
            if count == 0 { return nil }
            return count == FilesStore.nameMatchLimit ? "first \(count) files" : counted(count, "file", "files")
        case .files, .text:
            if let notice = files.replaceNotice { return notice }
            guard input.hasArgument else { return nil }
            var parts: [String] = []
            if !files.nameMatches.isEmpty {
                let count = files.nameMatches.count
                parts.append(count == FilesStore.nameMatchLimit ? "first \(count) names" : counted(count, "name", "names"))
            }
            if files.isIndexing || files.isSearchingText {
                parts.append("searching…")
            } else if let result = files.textResult, !result.files.isEmpty {
                let lines = result.isTruncated ? "first \(result.matchCount.formatted()) lines"
                    : counted(result.matchCount, "line", "lines")
                parts.append("\(lines) in \(counted(result.files.count, "file", "files"))")
            }
            return parts.joined(separator: ", ")
        case .git:
            guard let search = project.git.commitSearch, !search.commits.isEmpty else { return nil }
            let count = search.commits.count
            return count >= GitLog.pageSize ? "latest \(GitLog.pageSize) commits" : counted(count, "commit", "commits")
        case .tofu:
            guard let search = project.tofu.search else { return nil }
            let outputs = search.groups.reduce(0) { $0 + $1.outputs.count }
            let text = counted(search.matchCount, "resource", "resources") + ", " + counted(outputs, "output", "outputs")
            return search.isLoading ? text + ", loading…" : text
        default:
            return nil
        }
    }

    private static func counted(_ value: Int, _ one: String, _ many: String) -> String {
        "\(value.formatted()) \(value == 1 ? one : many)"
    }

    // MARK: Rows

    static func sections(for input: PaletteInput, project: ProjectModel, app: AppModel,
                         openSettings: @escaping @MainActor () -> Void) -> [PaletteSection] {
        let context = ActionContext(app: app, project: project)
        switch input.mode {
        case .text where input.argument.isEmpty: return [PaletteSection(items: legend(project))]
        case .findFile: return [PaletteSection(items: findFile(project))]
        case .text, .files: return search(input, project)
        case .commands: return [PaletteSection(items: commands(input.argument, context))]
        case .settings: return [PaletteSection(items: settings(input.argument, context, openSettings: openSettings))]
        case .git: return git(input, project, context)
        case .goTo: return [PaletteSection(items: goTo(input.argument, context))]
        case .terminal: return [PaletteSection(items: terminal(input.argument, project))]
        case .tofu: return tofu(input, project, context)
        }
    }

    /// A prefix's row in the empty menu.
    static func modeID(_ mode: PaletteMode) -> String { "mode.\(mode.rawValue)" }

    /// The empty menu: one row per prefix, which fills it in. The OpenTofu
    /// row only shows in OpenTofu projects.
    private static func legend(_ project: ProjectModel) -> [PaletteItem] {
        let order: [PaletteMode] = [.findFile, .files, .goTo, .commands, .git, .tofu, .terminal, .settings]
        return order.compactMap { mode in
            guard let prefix = mode.prefix else { return nil }
            if mode == .tofu && !project.tofu.hasConfiguration { return nil }
            return PaletteItem(id: modeID(mode), title: mode.title,
                               lead: .init(text: String(prefix), width: 12, isAccented: true),
                               detail: mode.placeholder, effect: .complete(String(prefix)))
        }
    }

    // MARK: Files

    /// `@`: the project's files, narrowed by what is typed.
    private static func findFile(_ project: ProjectModel) -> [PaletteItem] {
        let files = project.files
        if files.nameMatches.isEmpty {
            return [note(files.isSearchPending ? "Searching…" : "No matching file", isResult: true)]
        }
        return files.nameMatches.map { nameItem($0, project) }
    }

    /// A file or folder found by name: a file opens in a tab, and either is
    /// selected in the tree.
    private static func nameItem(_ match: FilesStore.NameMatch, _ project: ProjectModel) -> PaletteItem {
        PaletteItem(id: "name.\(match.path)", title: match.path + (match.isDirectory ? "/" : ""),
                    highlights: match.positions, isResult: true, verb: "open", copy: match.path,
                    truncatesMiddle: true,
                    effect: .run { project.revealAndOpen(match.path, isDirectory: match.isDirectory) })
    }

    // MARK: Search and replace

    static func matchID(_ path: String, _ line: Int) -> String { "line.\(path):\(line)" }

    /// Names first, then lines; with a replacement, the lines as they
    /// would become.
    private static func search(_ input: PaletteInput, _ project: ProjectModel) -> [PaletteSection] {
        let files = project.files
        guard input.hasArgument else {
            return [PaletteSection(items: [
                note("Type a file name, or text to find in files", detail: ".tf narrows to a type"),
                PaletteItem(id: "search.replace", title: "old => new", detail: "Replace text across the project",
                            effect: .complete("/old => new")),
            ])]
        }
        if let error = files.textSearchError, files.nameMatches.isEmpty { return [PaletteSection(items: [note(error)])] }
        let names = files.nameMatches.map { nameItem($0, project) }
        var replacing: PaletteMatchLine.Replacing?
        // Not while the lines are still an earlier text's: they would show
        // a replace that won't happen.
        if !files.isSearchPending, let replacement = files.replacement, let query = files.lastTextSearch?.query,
           let expression = try? query.expression() {
            replacing = .init(expression: expression, template: query.template(for: replacement))
        }
        let lines: [PaletteItem] = (files.textResult?.files ?? []).flatMap { file -> [PaletteItem] in
            file.matches.map { match in
                PaletteItem(id: matchID(file.path, match.line), title: match.preview,
                            lead: .init(text: "\(file.path):\(match.line)", width: 220),
                            match: PaletteMatchLine(match: match, replacing: replacing), isResult: true, verb: "open",
                            copy: files.replacement == nil ? "\(file.path):\(match.line)" : nil,
                            effect: files.replacement != nil ? .replace(path: file.path, line: match.line)
                                : .run { project.open(file.path, line: match.line, column: match.column) })
            }
        }
        if names.isEmpty && lines.isEmpty {
            let isSearching = files.isSearchPending || files.isSearchingText
            return [PaletteSection(items: [note(isSearching ? "Searching…" : "No matches", isResult: true)])]
        }
        if names.isEmpty { return [PaletteSection(items: lines)] }
        return [PaletteSection(title: "Names", items: names)]
            + (lines.isEmpty ? [] : [PaletteSection(title: "Text", items: lines)])
    }

    // MARK: Commands and settings

    /// `>`: the views by their `:` names when one is typed, then the
    /// actions.
    private static func commands(_ text: String, _ context: ActionContext) -> [PaletteItem] {
        let views = text.trimmingCharacters(in: .whitespaces).count < 2 ? [] : PaletteView.matching(text)
        let items = views.map { view($0, context) } + actions(MeridianCommands.paletteActions, matching: text, context)
        return items.isEmpty ? [note("No matching command")] : items
    }

    /// The enabled actions whose titles match, best first; all of them, in
    /// menu order, before anything is typed.
    private static func actions(_ actions: [MeridianAction], matching query: String,
                                _ context: ActionContext) -> [PaletteItem] {
        var scored: [(item: PaletteItem, score: Int, order: Int)] = []
        for (order, action) in actions.enumerated() where action.enabled(in: context) {
            let title = action.title(context)
            guard let match = PaletteMatch.match(query, in: title) else { continue }
            let item = PaletteItem(id: action.id, title: title, trailing: action.shortcutDescription,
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
            items.append(PaletteItem(id: "settings.open", title: "Open Settings…",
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

    /// `#`: what the typed git command will do and the commits the text
    /// finds, the likelier of the two first.
    private static func git(_ input: PaletteInput, _ project: ProjectModel, _ context: ActionContext) -> [PaletteSection] {
        let command = PaletteSection(items: gitCommand(input.argument, project, context))
        guard project.git.isRepository, let query = commitQuery(input) else { return [command] }
        let isCommand = GitCommandLine.isCommand(input.argument)
        let search = project.git.commitSearch
        let commits = (search?.commits ?? []).map { commit in
            PaletteItem(id: "commit.\(commit.hash)", title: commit.subject,
                        lead: .init(text: commit.shortHash, width: 72, isAccented: true),
                        detail: "\(commit.authorName), \(GitPopups.relative(commit.date))",
                        highlights: offsets(of: query, in: commit.subject), isResult: true, verb: "show",
                        copy: commit.hash, effect: .run {
                            project.show(.git)
                            project.git.openCommit(commit)
                        })
        }
        if commits.isEmpty {
            // Below a command, finding nothing needs no saying.
            if isCommand { return [command] }
            let text = search?.query != query ? "Searching commits…"
                : search?.error ?? "No commit with this message or hash"
            return [PaletteSection(items: [note(text, isResult: true)] + command.items)]
        }
        let found = PaletteSection(title: "Commits", items: commits)
        return isCommand ? [command, found] : [found, PaletteSection(title: "Or run", items: command.items)]
    }

    /// Where `text` first is in `title`, in any case, as character offsets.
    private static func offsets(of text: String, in title: String) -> [Int] {
        guard let range = title.range(of: text, options: .caseInsensitive) else { return [] }
        let start = title.distance(from: title.startIndex, to: range.lowerBound)
        return Array(start..<(start + title.distance(from: range.lowerBound, to: range.upperBound)))
    }

    /// What the typed git command will do, or examples.
    private static func gitCommand(_ text: String, _ project: ProjectModel, _ context: ActionContext) -> [PaletteItem] {
        let git = project.git
        guard git.isRepository else {
            return [note("Not a Git repository", detail: "Initialize one from Source Control")]
        }
        guard let command = GitCommandLine(text) else {
            return gitExamples.map { example in
                PaletteItem(id: "git.example.\(example.text)", title: example.text, detail: example.detail,
                            effect: .complete("#" + example.text))
            } + [note("Or a commit’s message or hash", detail: "fix the vpc, 3c176bf")]
        }
        /// The pane's own operation, when it can run now; else git in a terminal.
        func paneOrTerminal(_ action: MeridianAction, detail: String, fallback: [String]) -> PaletteItem {
            guard action.enabled(in: context) else { return gitTerminalItem(fallback, project) }
            return PaletteItem(id: action.id, title: action.title(context), detail: detail,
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
                                effect: .run {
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
                                detail: "\(count) staged \(count == 1 ? "file" : "files")",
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
                           effect: .run {
                               Task {
                                   _ = await project.terminal.runInteractive(command)
                                   project.git.scheduleRefresh()
                               }
                           })
    }

    // MARK: Go to, terminal, OpenTofu

    /// `:`: a view, or a line (and column) in the selected tab.
    private static func goTo(_ text: String, _ context: ActionContext) -> [PaletteItem] {
        if text.trimmingCharacters(in: .whitespaces).first?.isNumber == true, let project = context.project {
            return line(text, project)
        }
        let views = PaletteView.matching(text).map { view($0, context) }
        if views.isEmpty { return [note("No view called “\(text)”", detail: "tree, term, git, tofu, or a line number")] }
        return text.isEmpty ? views + [note("Or a line number in the open file", detail: "42 or 42:7")] : views
    }

    /// A view's row, with the shortcut that does the same.
    private static func view(_ view: PaletteView, _ context: ActionContext) -> PaletteItem {
        let action = switch view {
        case .tree: MeridianCommands.sidebarMode(.files)
        case .term: MeridianCommands.focusTerminal
        case .git: MeridianCommands.sidebarMode(.git)
        case .tofu: MeridianCommands.sidebarMode(.tofu)
        }
        let detail = switch view {
        case .tree: "Explorer"
        case .term: "Terminal"
        case .git: "Git"
        case .tofu: "OpenTofu"
        }
        return PaletteItem(id: "view.\(view.rawValue)", title: view.rawValue, detail: detail,
                           trailing: action.shortcutDescription, verb: "go", effect: .run { action.perform(context) })
    }

    private static func line(_ text: String, _ project: ProjectModel) -> [PaletteItem] {
        guard let buffer = project.editor.selected, buffer.content == .text else {
            return [note("No file to go to", detail: "Open a file first")]
        }
        guard let position = LinePosition(text) else {
            return [note("Not a line number", detail: "Line, or line:column")]
        }
        let title = position.column.map { "Go to Line \(position.line), Column \($0)" } ?? "Go to Line \(position.line)"
        let input = position.column.map { "\(position.line):\($0)" } ?? "\(position.line)"
        return [PaletteItem(id: "line", title: title, detail: buffer.url.lastPathComponent, verb: "go",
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
        return [PaletteItem(id: "terminal.run", title: line, detail: target,
                            effect: .run { _ = project.terminal.type(line) })]
    }

    /// Typed-in examples for an empty `%`.
    private static let tofuExamples: [(text: String, detail: String)] = [
        ("plan", "Choose the plan’s options and run it"),
        ("validate", "Validate the root module"),
        ("fmt", "Format the root module"),
        ("init", "Run tofu init, after asking"),
        ("state list", "List the state, in a terminal"),
        ("output", "Show the outputs, in a terminal"),
        ("workspace list", "List workspaces, in a terminal"),
    ]

    /// `%`: the tofu command, and the resources and outputs the text finds
    /// in every root's state (ADR 0028).
    private static func tofu(_ input: PaletteInput, _ project: ProjectModel, _ context: ActionContext) -> [PaletteSection] {
        let command = PaletteSection(items: tofuCommand(input.argument, project, context))
        guard project.tofu.hasConfiguration, let query = stateQuery(input) else { return [command] }
        let groups = project.tofu.search?.groups ?? []
        var resources: [PaletteItem] = []
        var outputs: [PaletteItem] = []
        var notes: [PaletteItem] = []
        for group in groups {
            let place = project.tofu.roots.count > 1 ? "\(group.root.displayName) (\(group.workspace))" : group.workspace
            for match in group.matches {
                guard let resource = group.state?.resources[match.resource] else { continue }
                resources.append(PaletteItem(
                    id: "resource.\(group.id).\(resource.address)", title: resource.address, detail: place,
                    highlights: characters(match.ranges, in: resource.address), isResult: true, verb: "inspect",
                    copy: resource.address, truncatesMiddle: true,
                    effect: .run { project.tofu.showResource(resource, in: group.root) }))
            }
            for match in group.outputs {
                let output = match.output
                // A sensitive value isn't read, so there is none to show or copy.
                outputs.append(PaletteItem(
                    id: "output.\(group.id).\(output.name)", title: output.address,
                    detail: output.value ?? "sensitive", trailing: project.tofu.roots.count > 1 ? place : nil,
                    highlights: characters(match.ranges, in: output.address), isResult: true, verb: "show",
                    copy: output.value, effect: .run {
                        project.tofu.select(group.root)
                        project.go(to: .tofu)
                    }))
            }
            if let text = group.note { notes.append(note("\(group.root.displayName): \(text)", isResult: true)) }
        }
        var sections = command.items.isEmpty ? [] : [command]
        if !resources.isEmpty { sections.append(PaletteSection(title: "Resources", items: resources)) }
        if !outputs.isEmpty { sections.append(PaletteSection(title: "Outputs", items: outputs)) }
        if resources.isEmpty && outputs.isEmpty && notes.isEmpty {
            if project.tofu.search?.query != query {
                notes = [note("Searching state…", isResult: true)]
            } else if project.tofu.roots.isEmpty {
                notes = [note("No root module to search", detail: "List roots in .meridian.toml under [tofu] roots",
                              isResult: true)]
            } else {
                notes = [note("No resource or output matches", isResult: true)]
            }
        }
        if !notes.isEmpty { sections.append(PaletteSection(items: notes)) }
        return sections
    }

    /// UTF-16 ranges of `text` as character offsets.
    private static func characters(_ ranges: [Range<Int>], in text: String) -> [Int] {
        var offset = 0
        var found: [Int] = []
        for (index, character) in text.enumerated() {
            if ranges.contains(where: { $0.contains(offset) }) { found.append(index) }
            offset += character.utf16.count
        }
        return found
    }

    /// The tofu command, or examples; empty for a state search.
    private static func tofuCommand(_ text: String, _ project: ProjectModel, _ context: ActionContext) -> [PaletteItem] {
        let tofu = project.tofu
        guard tofu.hasConfiguration else {
            return [note("No OpenTofu configuration here", detail: "No .tf or .tofu files in this project")]
        }
        guard let command = TofuCommandLine(text) else {
            return tofuExamples.map { example in
                PaletteItem(id: "tofu.example.\(example.text)", title: example.text, detail: example.detail,
                            effect: .complete("%" + example.text))
            } + [note("Or a resource or output in the state", detail: "aws_vpc.main, cidr_block=10.0, output.vpc_id")]
        }
        let root = tofu.selectedRoot
        /// One of the OpenTofu pane's actions for the shown root.
        func paneAction(_ action: MeridianAction) -> [PaletteItem] {
            guard action.enabled(in: context) else {
                return [note("No root module to run it in", detail: "Open the OpenTofu pane to pick one")]
            }
            return [PaletteItem(id: action.id, title: action.title(context), detail: root?.displayName,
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
                                effect: .run { tofu.runInTerminal(arguments) })]
        }
    }

    // MARK: Helpers

    private static func note(_ title: String, detail: String? = nil, isResult: Bool = false) -> PaletteItem {
        PaletteItem(id: "note.\(title)", title: title, detail: detail, isResult: isResult, effect: .note)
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
