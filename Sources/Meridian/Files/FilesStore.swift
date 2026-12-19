import AppKit
import MeridianCore
import os

/// The Files sidebar's state for one window: the lazily loaded tree, the
/// selection, the Power Menu's text and its searches (file names and the
/// text in files, ADR 0041), and
/// the plumbing that keeps them current (an
/// FSEvents stream and git's ignore rules).
///
/// The tree logic lives in `MeridianCore.FileTree`; this store does the I/O
/// around it. Folder listings run off the main actor and land back here;
/// git calls go through `Exec`. `rows` is the only array the list diffs.
@MainActor
@Observable
final class FilesStore {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "files")
    private static let signposter = OSSignposter(subsystem: "dev.meridian.app", category: "files")
    /// Name matches kept at most; past the best few hundred a fuzzy
    /// ranking is noise, and more would only slow the list down.
    nonisolated static let nameMatchLimit = 500

    /// The project folder.
    let root: URL

    /// Visible tree rows, depth first.
    private(set) var rows: [FileRow] = []
    /// The selected row's path.
    var selection: String?
    // MARK: Power Menu

    /// The Power Menu's text (ADR 0032), prefix included; changing it
    /// searches again after a short pause. Only the text mode (no prefix),
    /// `@` and `/` search here; the other modes are run by `CommandPalette`,
    /// with their searches in `GitStore` and `TofuStore`.
    var query = "" {
        didSet {
            if query != oldValue {
                replaceNotice = nil
                scheduleSearch(immediately: PaletteInput(oldValue).mode != paletteMode)
            }
        }
    }
    /// The mode and argument, read from `query`.
    var palette: PaletteInput { PaletteInput(query) }
    var paletteMode: PaletteMode { palette.mode }
    /// The text search's options, the menu's Aa and .* toggles.
    var caseSensitive = false {
        didSet { if caseSensitive != oldValue { scheduleSearch(immediately: true) } }
    }
    var useRegex = false {
        didSet { if useRegex != oldValue { scheduleSearch(immediately: true) } }
    }

    /// A file or folder whose name (or path) matched, best match first.
    struct NameMatch: Sendable {
        let path: String
        /// The matched characters' offsets in `path`.
        let positions: [Int]
        let isDirectory: Bool
    }
    private(set) var nameMatches: [NameMatch] = []
    /// The text search's matches, or nil when none ran for this query.
    private(set) var textResult: TextSearch.Result?
    /// Why the text search couldn't run (a malformed regular expression).
    private(set) var textSearchError: String?
    /// A text search is waiting to start or reading files.
    private(set) var isSearchingText = false
    /// The results shown are for an earlier query: Return waits for the
    /// new ones rather than opening what was there before.
    private(set) var isSearchPending = false

    /// What replaces the text found, from `/old => new`; nil when the
    /// Power Menu isn't replacing. With the regular-expression toggle on it
    /// is a template, with `$1` for a capture group.
    var replacement: String? {
        paletteMode == .files ? PaletteReplacement(palette.argument).replacement : nil
    }
    /// The query and files of the text search on screen, which a replace
    /// works through: every file the search read, not only the first
    /// `TextSearch.matchLimit` matches it lists. Nil while none ran.
    private(set) var lastTextSearch: (query: TextSearch.Query, types: FileTypeQuery, paths: [String])?
    /// A replace is changing files, or the search after it hasn't
    /// finished: another one would work from stale lines.
    var isReplacing = false
    /// What the last replace did ("Replaced 12 matches in 3 files"), shown
    /// in the status line until the query changes.
    var replaceNotice: String?
    /// The text of tabs with unsaved edits, by path, which the text search
    /// reads in place of the files on disk (set by `ProjectModel`).
    @ObservationIgnored var unsavedTexts: @MainActor () -> [String: String] = { [:] }
    /// Building the filter's index (the first filter in a big project).
    private(set) var isIndexing = false
    /// Why the root folder couldn't be listed, if it couldn't.
    private(set) var rootError: String?
    /// Whether the project is inside a git work tree; nil until known.
    private(set) var isGitRepository: Bool?
    /// Whether the Power Menu is open. It opens from its shortcuts and
    /// closes on Escape, a click outside it, or running a row.
    private(set) var isSearchOpen = false
    /// Incremented when the menu's line should take the caret: on opening,
    /// and when a shortcut switches the mode of an open menu.
    private(set) var searchFocusRequest = 0
    /// The mode a shortcut asked for when it opened the menu empty: its row
    /// starts chosen in the list of prefixes, so Return fills it in.
    private(set) var suggestedMode: PaletteMode?
    /// The tree should take the keyboard, at once or when it is next
    /// shown; the table clears it.
    var wantsTreeFocus = false
    /// A New File, New Folder or Rename waiting for a name. Kept here rather
    /// than in the sidebar view so menu shortcuts can ask for one too.
    var namePrompt: FileNamePrompt?
    /// The item waiting for the Move to Trash confirmation.
    var trashCandidate: String?

    @ObservationIgnored private var tree = FileTree()
    @ObservationIgnored private var loads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var watcher: DirectoryWatcher?
    /// Called after each batch of file system changes, so git's status
    /// and OpenTofu's roots follow the work tree without
    /// a second FSEvents stream. Nil means "anything may have changed"
    /// (the Explorer menu's Refresh).
    /// The flag says whether anything outside git-ignored folders changed.
    @ObservationIgnored var onChange: ((DirectoryWatcher.Batch?, Bool) -> Void)?
    @ObservationIgnored private var index: FileIndex?
    @ObservationIgnored private var indexTask: Task<FileIndex, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var ignoreRefresh: Task<Void, Never>?
    @ObservationIgnored private var ignoreRefreshPending = false
    @ObservationIgnored private var contextProvider: @MainActor () -> ExecutionContext = { ExecutionContext() }
    @ObservationIgnored private var started = false

    init(root: URL) {
        self.root = root
    }

    // MARK: Lifecycle

    /// Lists the root, finds git's ignore rules and starts watching. Called
    /// once when the window's model is created. The first rows are published
    /// only once both the listing and the ignore rules are in, so ignored
    /// folders don't flash up and disappear.
    func start(visibility: FileVisibility, context: @escaping @MainActor () -> ExecutionContext) {
        guard !started else { return }
        started = true
        contextProvider = context
        tree.visibility = visibility

        let root = root
        let path = ProjectRef.canonicalPath(root.path)
        watcher = DirectoryWatcher(root: path) { [weak self] batch in
            Task { @MainActor in self?.apply(batch) }
        }

        Task {
            // The listing, the repo check and the ignore query run at once:
            // the first rows wait for all three, so none waits for another
            // (outside a repo the ignore query just fails, quietly).
            async let listing = Self.list(root, "")
            async let repo = detectRepository()
            async let ignored = fetchIgnored(quietly: true)
            let isRepo = await repo
            isGitRepository = isRepo
            let rules = await ignored
            if isRepo, let rules { tree.visibility.ignored = rules }
            if isRepo, rules == nil { Self.log.error("git ignore query failed at launch") }
            switch await listing {
            case .success(let entries):
                tree.setChildren(entries, of: "")
                rootError = nil
            case .failure(let error):
                rootError = error.localizedDescription
            }
            publish()
        }
    }

    /// Stops the FSEvents stream and any work in flight; the window closed.
    func stop() {
        watcher?.stop()
        watcher = nil
        loads.values.forEach { $0.cancel() }
        loads.removeAll()
        searchTask?.cancel()
        indexTask?.cancel()
        ignoreRefresh?.cancel()
    }

    // MARK: Visibility

    /// Applies View › Show Hidden / Show Ignored Files and `.meridian.toml`
    /// excludes.
    func updateVisibility(showHidden: Bool, showIgnored: Bool, excludes: [String]) {
        let allExcludes = FileVisibility.builtInExcludes + excludes
        guard tree.visibility.showHidden != showHidden || tree.visibility.showIgnored != showIgnored
                || tree.visibility.excludes != allExcludes else { return }
        tree.visibility.showHidden = showHidden
        tree.visibility.showIgnored = showIgnored
        if tree.visibility.excludes != allExcludes {
            tree.visibility.excludes = allExcludes
            index = nil
        }
        publish()
        if isSearching { scheduleSearch(immediately: true, again: true) }
    }

    // MARK: Expansion

    /// Whether `path` is an expanded folder.
    func isExpanded(_ path: String) -> Bool { tree.isExpanded(path) }

    /// The entry at `path`, if loaded.
    func entry(at path: String) -> FileEntry? { tree.entry(at: path) }

    /// Whether `path` is a folder loaded in the tree.
    func isDirectory(_ path: String) -> Bool {
        tree.entry(at: path)?.isDirectory ?? false
    }

    /// Expands or collapses a folder, listing it on first expansion.
    /// Collapsing cancels a listing still in flight.
    func setExpanded(_ path: String, _ expanded: Bool) {
        guard tree.entry(at: path)?.isDirectory == true else { return }
        tree.setExpanded(path, expanded)
        if expanded, tree.needsListing(path) {
            loads[path] = Task { await load(path) }
        } else if !expanded, let task = loads.removeValue(forKey: path) {
            task.cancel()
            tree.invalidate(path)
        }
        publish()
    }

    /// Flips a folder's expansion.
    func toggle(_ path: String) {
        setExpanded(path, !tree.isExpanded(path))
    }

    /// Expands every folder above `path`, listing them as needed, then
    /// selects it (favorites, "reveal in tree").
    func reveal(_ path: String) async {
        query = ""
        var ancestors: [String] = []
        var parent = FileEntry.parent(of: path)
        while !parent.isEmpty {
            ancestors.insert(parent, at: 0)
            parent = FileEntry.parent(of: parent)
        }
        for folder in ancestors {
            guard tree.contains(folder) else { break }
            tree.setExpanded(folder, true)
            if tree.needsListing(folder) { await load(folder) }
        }
        publish()
        if tree.contains(path) { selection = path }
    }

    /// Lists `path` and records the result.
    private func load(_ path: String) async {
        let state = Self.signposter.beginInterval("list", id: Self.signposter.makeSignpostID(), "\(path, privacy: .private)")
        let result = await Self.list(root, path)
        Self.signposter.endInterval("list", state)
        loads.removeValue(forKey: path)
        guard !Task.isCancelled, tree.contains(path) else { return }
        switch result {
        case .success(let entries): tree.setChildren(entries, of: path)
        case .failure(let error):
            Self.log.error("listing failed: \(error.localizedDescription, privacy: .public)")
            tree.listingFailed(path)
        }
        publish()
    }

    /// Reads a folder off the main actor.
    nonisolated private static func list(_ root: URL, _ path: String) async -> Result<[FileEntry], any Error> {
        await Task.detached(priority: .userInitiated) {
            Result { try DirectoryReader.list(root: root, relativePath: path) }
        }.value
    }

    /// Recomputes the rows from the tree.
    private func publish() {
        rows = tree.rows()
    }

    // MARK: File system changes

    /// Lists again the loaded folders that changed (keeping expansion and
    /// selection, which are by path), then refreshes git's ignore rules and
    /// forgets the filter index.
    private func apply(_ batch: DirectoryWatcher.Batch) {
        var folders = Set(batch.directories.filter { !tree.needsListing($0) && tree.contains($0) })
        for subtree in batch.subtrees { folders.formUnion(tree.listedFolders(under: subtree)) }
        for folder in folders where loads[folder] == nil {
            loads[folder] = Task { await load(folder) }
        }
        // Changes only inside folders git ignores (`node_modules` during a
        // build, `.terraform` during `tofu init`) can't change git's status,
        // its ignore rules or the index, which lists no ignored files: they
        // skip all three, so a build doesn't start git a dozen times a
        // second (Phase 13). The batch still goes out: OpenTofu watches
        // `.terraform`.
        let touchesWorkTree = !batch.subtrees.isEmpty || batch.directories.contains { !isGitIgnoredFolder($0) }
        if touchesWorkTree { index = nil }
        onChange?(batch, touchesWorkTree)
        if touchesWorkTree, isGitRepository == true { refreshIgnored() }
        if isSearching { scheduleSearch(immediately: true, again: true) }
    }

    /// Whether git ignores the folder at `path` (or a folder above it).
    private func isGitIgnoredFolder(_ path: String) -> Bool {
        isGitRepository == true && tree.visibility.gitIgnoresFolder(path)
    }

    /// Re-runs the ignore query after changes, at most one at a time (a
    /// burst of changes leads to one more run, not one per batch).
    func refreshIgnored() {
        if ignoreRefresh != nil {
            ignoreRefreshPending = true
            return
        }
        ignoreRefresh = Task {
            let ignored = await fetchIgnored()
            if tree.visibility.ignored != ignored {
                tree.visibility.ignored = ignored
                publish()
            }
            ignoreRefresh = nil
            if ignoreRefreshPending {
                ignoreRefreshPending = false
                refreshIgnored()
            }
        }
    }

    // MARK: Git

    private func detectRepository() async -> Bool {
        let result = try? await Exec.shared.run(
            "git", ["rev-parse", "--is-inside-work-tree"], in: root, context: contextProvider(),
            options: ExecOptions(timeout: .seconds(10), purpose: .gitBackgroundRead, throwsOnFailure: false))
        return result?.succeeded == true && result?.output.hasPrefix("true") == true
    }

    private func fetchIgnored() async -> IgnoredPaths {
        await fetchIgnored(quietly: false) ?? tree.visibility.ignored
    }

    /// git's ignored paths, or nil when the query fails (logged unless
    /// `quietly`: at launch it runs before the folder is known to be a repo).
    private func fetchIgnored(quietly: Bool) async -> IgnoredPaths? {
        do {
            let result = try await Exec.shared.run(
                "git", IgnoredPaths.gitArguments, in: root, context: contextProvider(),
                options: ExecOptions(timeout: .seconds(30), purpose: .gitBackgroundRead))
            return IgnoredPaths(gitOutput: result.output)
        } catch {
            if !quietly { Self.log.error("git ignore query failed: \(error.summary, privacy: .public)") }
            return nil
        }
    }

    // MARK: File operations

    /// The folder new items go in: the selected folder, the selected file's
    /// folder, or the project root when nothing is selected.
    var targetFolder: String {
        guard let selection, !selection.isEmpty else { return "" }
        return isDirectory(selection) ? selection : FileEntry.parent(of: selection)
    }

    /// File › New File… (Command-N): asks for a name in `targetFolder`.
    func requestNewFile(in folder: String? = nil) {
        namePrompt = .newFile(in: folder ?? targetFolder)
    }

    /// File › New Folder… (Shift-Command-N).
    func requestNewFolder(in folder: String? = nil) {
        namePrompt = .newFolder(in: folder ?? targetFolder)
    }

    /// File › Rename… (Command-R): renames the selected item.
    func requestRename(_ path: String? = nil) {
        guard let path = path ?? selection, !path.isEmpty else { return }
        namePrompt = .rename(path)
    }

    /// File › Move to Trash… (Command-Delete in the tree): asks first.
    func requestTrash(_ path: String? = nil) {
        guard let path = path ?? selection, !path.isEmpty else { return }
        trashCandidate = path
    }

    // MARK: Search

    /// Opens the Power Menu empty, listing the prefixes; nothing typed
    /// before comes back.
    func openPowerMenu() {
        show("", suggesting: nil)
    }

    /// Opens the Power Menu for `mode` (Command-P for `@`, Command-F for
    /// text), still empty: the line never holds anything the user didn't
    /// type, so the mode's prefix is only the chosen row. A menu that is
    /// already open with something typed switches to the mode, keeping what
    /// follows the old prefix.
    func openSearch(_ mode: PaletteMode) {
        var text = ""
        if isSearchOpen, palette.hasArgument {
            text = query
            if mode != paletteMode {
                let argument = replacement == nil ? palette.argument : PaletteReplacement(palette.argument).find
                text = PaletteInput.text(mode, argument: argument)
            }
        }
        show(text, suggesting: mode)
    }

    /// `:` or `/` pressed in the tree, the Git page or the state tree: the
    /// menu with that character typed.
    func openSearch(typing mode: PaletteMode) {
        show(PaletteInput.text(mode, argument: ""), suggesting: nil)
    }

    private func show(_ text: String, suggesting mode: PaletteMode?) {
        query = text
        suggestedMode = mode
        isSearchOpen = true
        searchFocusRequest += 1
    }

    /// Edit › Find › Search and Replace (Option-Command-F): the menu empty
    /// with `/` chosen, or on `/text => ` when it is already open with text
    /// to find.
    func openReplace() {
        let input = palette
        var find = ""
        if input.mode == .text {
            find = input.argument.trimmingCharacters(in: .whitespaces)
        } else if input.mode == .files {
            find = PaletteReplacement(input.argument).find
        }
        show(find.isEmpty ? "" : "/\(find) => ", suggesting: .files)
    }

    /// The menu closed: its searches stop, and its text and results go.
    func closeSearch() {
        query = ""
        isSearchOpen = false
    }

    /// Searches again now, after a replace changed the text.
    func rerunSearch() {
        scheduleSearch(immediately: true, again: true)
    }

    /// `:tree`: the tree takes the keyboard.
    func focusTree() {
        wantsTreeFocus = true
    }

    /// Whether the query searches files. `@` does before anything is typed
    /// after it, listing every file.
    private var isSearching: Bool {
        let input = palette
        return input.mode == .findFile || (input.mode == .files || input.mode == .text) && input.hasArgument
    }

    /// The text search for the current query. Types (`.tf`) narrow the
    /// files only when there is text to find in them; a query of types
    /// alone is searched as text (ADR 0023), except in `/`, where it lists
    /// the files of that type and there is nothing to read them for. `@`
    /// never reads files.
    private func textQuery() -> (query: TextSearch.Query, types: FileTypeQuery)? {
        let input = palette
        guard input.mode != .findFile else { return nil }
        let replace = PaletteReplacement(input.argument)
        let text = input.mode == .files ? replace.find : input.argument
        let parsed = FileTypeQuery(text)
        let narrows = parsed.hasTypes && !parsed.text.isEmpty
        if input.mode == .files, parsed.hasTypes, !narrows, replace.replacement == nil { return nil }
        return (TextSearch.Query(text: narrows ? parsed.text : text, caseSensitive: caseSensitive, isRegex: useRegex),
                narrows ? parsed : FileTypeQuery(""))
    }

    /// Runs the searches for the current query after a short pause (none
    /// when `immediately`), replacing any still running: in `@`, file names
    /// only; in `/`, names first and then the text in the files; with no
    /// prefix, or with a replacement, the text only. A change that leaves
    /// the text to find as it was, such as typing the replacement, keeps
    /// its results unless `again`.
    private func scheduleSearch(immediately: Bool = false, again: Bool = false) {
        guard isSearching else {
            searchTask?.cancel()
            nameMatches = []
            isSearchPending = false
            clearTextSearch()
            return
        }
        let findsFile = paletteMode == .findFile
        let names = findsFile || (paletteMode == .files && replacement == nil)
            ? FileTypeQuery(palette.argument.trimmingCharacters(in: .whitespaces)) : nil
        let text = textQuery()
        if !again, names == nil, !isSearchingText, let text, let last = lastTextSearch,
           last.query == text.query, last.types == text.types {
            searchTask?.cancel()
            nameMatches = []
            isSearchPending = false
            return
        }
        searchTask?.cancel()
        isSearchPending = true
        isSearchingText = text != nil
        searchTask = Task {
            if !immediately { try? await Task.sleep(for: .milliseconds(80)) }
            guard !Task.isCancelled else { return }
            let index = await currentIndex()
            guard !Task.isCancelled else { return }
            let visibility = tree.visibility
            var found: [NameMatch] = []
            if let names {
                found = await Task.detached(priority: .userInitiated) {
                    Self.matchNames(in: index, query: names, visibility: visibility, includesFolders: !findsFile)
                }.value
                guard !Task.isCancelled else { return }
            }
            nameMatches = found
            // The names are on top, so Return can go by them already.
            if !found.isEmpty { isSearchPending = false }
            guard let text else {
                clearTextSearch()
                isSearchPending = false
                return
            }
            // Each run reads files, so it waits a little longer than names.
            if !immediately { try? await Task.sleep(for: .milliseconds(170)) }
            guard !Task.isCancelled else { return }
            await searchText(text.query, types: text.types, index: index, visibility: visibility)
        }
    }

    private func clearTextSearch() {
        lastTextSearch = nil
        textResult = nil
        textSearchError = nil
        isSearchingText = false
        isReplacing = false
    }

    /// Reads the index's files off the main actor and matches their lines.
    private func searchText(_ query: TextSearch.Query, types: FileTypeQuery, index: FileIndex,
                            visibility: FileVisibility) async {
        let root = root
        let overrides = unsavedTexts()
        let work = Task.detached(priority: .userInitiated) { () -> ([String], Result<TextSearch.Result, any Error>) in
            var paths = index.files.filter { types.accepts(Self.name(of: $0)) && Self.isShown($0, visibility) }
            if types.hasTypes { paths += Self.ignoredFiles(of: types, visibility).sorted() }
            return (paths, Result { try TextSearch.run(root: root, paths: paths, query: query, overrides: overrides) })
        }
        let (paths, outcome) = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        clearTextSearch()
        isSearchPending = false
        switch outcome {
        case .success(let result):
            textResult = result
            lastTextSearch = (query, types, paths)
            if !query.isRegex { Self.shareFindString(query.text) }
        case .failure:
            textSearchError = "Not a valid regular expression"
        }
    }

    /// Puts a plain-text query on the system's find pasteboard, as Mac
    /// find fields do, so Find Next (Command-G) steps through it in the
    /// open file and other apps' find fields start from it.
    private static func shareFindString(_ text: String) {
        let pasteboard = NSPasteboard(name: .find)
        guard pasteboard.string(forType: .string) != text else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// The whole-project index, built on first use: git's file list in a
    /// repo, a walk of the folder otherwise.
    private func currentIndex() async -> FileIndex {
        if let index { return index }
        if let indexTask { return await indexTask.value }
        isIndexing = true
        let root = root
        let visibility = tree.visibility
        let isRepo = isGitRepository == true
        let context = contextProvider()
        let task = Task<FileIndex, Never> {
            if isRepo, let result = try? await Exec.shared.run(
                "git", FileIndex.gitArguments, in: root, context: context,
                options: ExecOptions(timeout: .seconds(60), purpose: .gitBackgroundRead)) {
                return await Task.detached { FileIndex(gitOutput: result.output) }.value
            }
            return await Task.detached { FileIndex.walk(root: root, visibility: visibility) }.value
        }
        indexTask = task
        let built = await task.value
        index = built
        indexTask = nil
        isIndexing = false
        return built
    }

    /// Matches names in the index and keeps the best `nameMatchLimit`.
    /// Loose git-ignored files match too. With file types (ADR 0023) only
    /// files of those types match; with types alone every such file does,
    /// its type highlighted. Text with a `/` in it (`envs/prod/main`) is
    /// matched against the whole path, not only the name (ADR 0032). With
    /// no query at all every file is listed, by path.
    nonisolated private static func matchNames(in index: FileIndex, query: FileTypeQuery,
                                               visibility: FileVisibility, includesFolders: Bool) -> [NameMatch] {
        var scored: [(match: NameMatch, score: Int)] = []
        let ignored = ignoredFiles(of: query, visibility)
        let matchesPaths = query.text.contains("/")
        // A leading or trailing slash only says "a path": fuzzy matching
        // needs no anchor.
        let text = matchesPaths ? query.text.trimmingCharacters(in: CharacterSet(charactersIn: "/")) : query.text
        func consider(_ path: String, isFile: Bool) {
            let name = name(of: path)
            if query.hasTypes && !(isFile && query.accepts(name)) { return }
            var positions: [Int]
            var score = 0
            if text.isEmpty {
                positions = query.typePositions(in: name)
            } else {
                guard let match = FuzzyMatch.match(text, in: matchesPaths ? path : name) else { return }
                positions = match.positions
                score = match.score
            }
            guard ignored.contains(path) || isShown(path, visibility) else { return }
            if text.isEmpty || !matchesPaths {
                let nameStart = path.count - name.count
                positions = positions.map { $0 + nameStart }
            }
            scored.append((NameMatch(path: path, positions: positions, isDirectory: !isFile), score))
        }
        index.files.forEach { consider($0, isFile: true) }
        ignored.forEach { consider($0, isFile: true) }
        if includesFolders && !query.hasTypes { index.folders.forEach { consider($0, isFile: false) } }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.match.path < $1.match.path }
        return scored.prefix(nameMatchLimit).map(\.match)
    }

    /// Git-ignored files (of the query's types, if it has any) that the
    /// index leaves out: loose ones only, never those inside an ignored
    /// folder, and not ones the excludes or hidden rules hide (ADR 0023).
    nonisolated private static func ignoredFiles(of types: FileTypeQuery, _ visibility: FileVisibility) -> Set<String> {
        visibility.ignored.looseFiles.filter {
            types.accepts(name(of: $0)) && visibility.shows($0)
        }
    }

    /// The last component of an index path.
    nonisolated private static func name(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// Applies hidden and exclude rules to an index path, component by
    /// component (git's index already leaves out what git ignores).
    nonisolated private static func isShown(_ path: String, _ visibility: FileVisibility) -> Bool {
        visibility.shows(path)
    }

    /// Selects the parent folder of the selection (Command-Up).
    func selectParent() {
        guard let selection else { return }
        let parent = FileEntry.parent(of: selection)
        if !parent.isEmpty { self.selection = parent }
    }

    /// Collapses every folder in the tree (the Explorer menu's Collapse All).
    /// Listings still in flight for folders other than the root are
    /// cancelled; the folders list again when next expanded.
    func collapseAll() {
        for (path, task) in loads where !path.isEmpty {
            task.cancel()
            loads.removeValue(forKey: path)
        }
        tree.collapseAll()
        publish()
    }

    /// Lists every loaded folder again and re-reads git's ignore rules (the
    /// Explorer menu's Refresh), for changes FSEvents missed, such as on a
    /// network volume.
    func refreshAll() {
        for folder in tree.listedFolders where loads[folder] == nil {
            loads[folder] = Task { await load(folder) }
        }
        index = nil
        onChange?(nil, true)
        if isGitRepository == true { refreshIgnored() }
        if isSearching { scheduleSearch(immediately: true, again: true) }
    }

    /// Lists `folder` again now, after a file operation, without waiting for
    /// FSEvents.
    func refresh(_ folder: String) {
        guard tree.contains(folder), !tree.needsListing(folder) else { return }
        loads[folder] = Task { await load(folder) }
    }
}
