import AppKit
import MeridianCore
import os

/// The Files sidebar's state for one window: the lazily loaded tree, the
/// selection, the title bar's search (file names or text, ADR 0015), and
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
    /// Name matches shown at most; past the best few hundred a fuzzy
    /// ranking is noise, and more would only slow the list down.
    nonisolated static let filterLimit = 500
    /// Files shown at most for a type-only filter (`.tf`), where every match
    /// is as good as the next. ADR 0005's table handles this many rows.
    nonisolated static let typeFilterLimit = 10_000

    /// The project folder.
    let root: URL

    /// Visible tree rows, depth first.
    private(set) var rows: [FileRow] = []
    /// Rows for the current filter, or nil when there is no filter.
    private(set) var filterRows: [FileRow]?
    /// What the list shows: the filter's rows while filtering, else the tree.
    var displayedRows: [FileRow] { filterRows ?? rows }

    /// The selected row's path.
    var selection: String?
    /// The search field's text; changing it searches again after a short pause.
    var query = "" {
        didSet {
            if query != oldValue {
                replaceNotice = nil
                scheduleFilter()
            }
        }
    }
    /// What the search field looks for: file names, filtering the tree, or
    /// text in the files, listing matching lines in its place.
    var searchScope: SearchScope = .files {
        didSet { if searchScope != oldValue { scheduleFilter(immediately: true) } }
    }
    /// Text scope options, the field's Aa and .* toggles.
    var caseSensitive = false {
        didSet { if caseSensitive != oldValue && searchScope == .text { scheduleFilter(immediately: true) } }
    }
    var useRegex = false {
        didSet { if useRegex != oldValue && searchScope == .text { scheduleFilter(immediately: true) } }
    }
    /// The text search's matches, or nil when no text search is showing.
    private(set) var textResult: TextSearch.Result?
    /// Why the text search couldn't run (a malformed regular expression).
    private(set) var textSearchError: String?
    /// A text search is reading files.
    private(set) var isSearchingText = false
    /// Whether the side pane shows text matches in place of the tree.
    var showsTextSearch: Bool {
        searchScope == .text && !query.trimmingCharacters(in: .whitespaces).isEmpty
    }
    /// Whether the Text scope's replace row shows under the field (ADR
    /// 0027). Opened by the field's chevron or Search and Replace
    /// (Option-Command-F); it only shows in the Text scope.
    var isReplaceOpen = false
    /// The replace row's text: literal, or a template with `$1` capture
    /// groups when the regular-expression toggle is on.
    var replacement = ""
    /// The replace row is open and the field is on Text.
    var showsReplace: Bool { isReplaceOpen && searchScope == .text }
    /// The query and files of the text search on screen, which a replace
    /// works through: every file the search read, not only the first
    /// `TextSearch.matchLimit` matches it lists. Nil while none ran.
    private(set) var lastTextSearch: (query: TextSearch.Query, paths: [String])?
    /// What the last replace did ("Replaced 12 matches in 3 files"), shown
    /// over the results until the query changes.
    var replaceNotice: String?
    /// Incremented to focus the replace row's field.
    private(set) var replaceFocusRequest = 0
    /// The text of tabs with unsaved edits, by path, which the text search
    /// reads in place of the files on disk (set by `ProjectModel`).
    @ObservationIgnored var unsavedTexts: @MainActor () -> [String: String] = { [:] }
    /// Building the filter's index (the first filter in a big project).
    private(set) var isIndexing = false
    /// Why the root folder couldn't be listed, if it couldn't.
    private(set) var rootError: String?
    /// Whether the project is inside a git work tree; nil until known.
    private(set) var isGitRepository: Bool?
    /// Incremented by View › Search Files and Search Text; the view
    /// focuses the field.
    private(set) var searchFocusRequest = 0
    /// Whether the title bar shows the search field in place of its
    /// magnifying glass. It opens from the glass, Command-P or
    /// Shift-Command-F and closes from its x, Escape, or losing focus
    /// while empty.
    private(set) var isSearchOpen = false
    /// Incremented when the tree should take keyboard focus.
    private(set) var treeFocusRequest = 0
    /// A New File, New Folder or Rename waiting for a name. Kept here rather
    /// than in the sidebar view so menu shortcuts can ask for one too.
    var namePrompt: FileNamePrompt?
    /// The item waiting for the Move to Trash confirmation.
    var trashCandidate: String?

    @ObservationIgnored private var tree = FileTree()
    @ObservationIgnored private var loads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var watcher: DirectoryWatcher?
    /// Called after each batch of file system changes, so git's status
    /// follows the work tree without a second FSEvents stream.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var index: FileIndex?
    @ObservationIgnored private var indexTask: Task<FileIndex, Never>?
    @ObservationIgnored private var filterTask: Task<Void, Never>?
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
            async let listing = Self.list(root, "")
            async let repo = detectRepository()
            let isRepo = await repo
            isGitRepository = isRepo
            if isRepo { tree.visibility.ignored = await fetchIgnored() }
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
        filterTask?.cancel()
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
        if filterRows != nil || textResult != nil { scheduleFilter(immediately: true) }
    }

    // MARK: Expansion

    /// Whether `path` is an expanded folder.
    func isExpanded(_ path: String) -> Bool { tree.isExpanded(path) }

    /// The entry at `path`, if loaded.
    func entry(at path: String) -> FileEntry? { tree.entry(at: path) }

    /// Whether `path` is a folder, whether it is loaded in the tree or only
    /// shown as a filter result.
    func isDirectory(_ path: String) -> Bool {
        if let entry = tree.entry(at: path) { return entry.isDirectory }
        return filterRows?.first { $0.path == path }?.isDirectory ?? false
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
        index = nil
        onChange?()
        if isGitRepository == true { refreshIgnored() }
        if filterRows != nil || textResult != nil { scheduleFilter(immediately: true) }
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
        do {
            let result = try await Exec.shared.run(
                "git", IgnoredPaths.gitArguments, in: root, context: contextProvider(),
                options: ExecOptions(timeout: .seconds(30), purpose: .gitBackgroundRead))
            return IgnoredPaths(gitOutput: result.output)
        } catch {
            Self.log.error("git ignore query failed: \(error.summary, privacy: .public)")
            return tree.visibility.ignored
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

    /// The search field's scopes (ADR 0015): file names, text, and in
    /// OpenTofu projects the resources in their states (ADR 0028), which
    /// `TofuStore` searches; the Explorer shows its results.
    enum SearchScope: String, CaseIterable, Sendable {
        case files, text, state

        var title: String {
            switch self {
            case .files: "Files"
            case .text: "Text"
            case .state: "State"
            }
        }
    }

    /// The magnifying glass with `scope` nil, the last scope used; Edit ›
    /// Find › Find (Command-F) and View › Search Text in Files
    /// (Shift-Command-F) on Text; View › Search Files (Command-P) on
    /// Files: opens the field in the title bar and focuses it.
    func openSearch(_ scope: SearchScope?) {
        if let scope { searchScope = scope }
        isSearchOpen = true
        searchFocusRequest += 1
    }

    /// Edit › Find › Search and Replace (Option-Command-F): the field on
    /// Text with the replace row open, the query focused when empty and
    /// the replacement otherwise.
    func openReplace() {
        searchScope = .text
        isSearchOpen = true
        isReplaceOpen = true
        if query.isEmpty { searchFocusRequest += 1 } else { replaceFocusRequest += 1 }
    }

    /// The field's chevron: shows or hides the replace row.
    func toggleReplace() {
        isReplaceOpen.toggle()
        if isReplaceOpen { replaceFocusRequest += 1 } else { searchFocusRequest += 1 }
    }

    /// The field's x, Escape, or focus leaving an empty field: clears the
    /// search, so the tree comes back, and shows the glass again. The
    /// replacement text is kept for next time; the row closes.
    func closeSearch() {
        query = ""
        isSearchOpen = false
        isReplaceOpen = false
    }

    /// Searches again now, after a replace changed the text.
    func rerunSearch() {
        scheduleFilter(immediately: true)
    }

    /// Down in the search field: the tree takes the keyboard, so the arrows
    /// and Return work on the results.
    func focusTree() {
        treeFocusRequest += 1
    }

    /// Runs the search for the current query and scope after a short pause
    /// (none when `immediately`), replacing any search still running.
    private func scheduleFilter(immediately: Bool = false) {
        filterTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            filterRows = nil
            clearTextSearch()
            return
        }
        let parsed = FileTypeQuery(trimmed)
        switch searchScope {
        case .state:
            filterRows = nil
            clearTextSearch()
        case .files:
            clearTextSearch()
            scheduleNameFilter(parsed, immediately: immediately)
        case .text:
            filterRows = nil
            // Types narrow the files only when there is text to find in
            // them; a query of types alone is searched as text (ADR 0023).
            let types = parsed.hasTypes && !parsed.text.isEmpty ? parsed : FileTypeQuery("")
            let text = types.hasTypes ? parsed.text : query
            scheduleTextSearch(TextSearch.Query(text: text, caseSensitive: caseSensitive, isRegex: useRegex),
                               types: types, immediately: immediately)
        }
    }

    private func clearTextSearch() {
        lastTextSearch = nil
        textResult = nil
        textSearchError = nil
        isSearchingText = false
    }

    private func scheduleNameFilter(_ query: FileTypeQuery, immediately: Bool) {
        filterTask = Task {
            if !immediately { try? await Task.sleep(for: .milliseconds(80)) }
            guard !Task.isCancelled else { return }
            let index = await currentIndex()
            guard !Task.isCancelled else { return }
            let visibility = tree.visibility
            let rows = await Task.detached(priority: .userInitiated) {
                Self.filter(index, query: query, visibility: visibility)
            }.value
            guard !Task.isCancelled else { return }
            filterRows = rows
            selection = rows.first { !$0.matches.isEmpty && !$0.isDirectory }?.path ?? rows.first?.path
        }
    }

    /// Reads the index's files off the main actor and matches their lines.
    /// Waits longer than the name filter, since each run reads files.
    private func scheduleTextSearch(_ query: TextSearch.Query, types: FileTypeQuery, immediately: Bool) {
        filterTask = Task {
            if !immediately { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            isSearchingText = true
            let index = await currentIndex()
            guard !Task.isCancelled else { return }
            let root = root
            let visibility = tree.visibility
            let overrides = unsavedTexts()
            let work = Task.detached(priority: .userInitiated) { () -> ([String], Result<TextSearch.Result, any Error>) in
                var paths = index.files.filter { types.accepts(Self.name(of: $0)) && Self.isShown($0, visibility) }
                if types.hasTypes { paths += Self.ignoredFiles(of: types, visibility).sorted() }
                return (paths, Result { try TextSearch.run(root: root, paths: paths, query: query, overrides: overrides) })
            }
            let (paths, outcome) = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            isSearchingText = false
            switch outcome {
            case .success(let result):
                textResult = result
                textSearchError = nil
                lastTextSearch = (query, paths)
                if !query.isRegex { Self.shareFindString(query.text) }
            case .failure:
                textResult = nil
                textSearchError = "Not a valid regular expression"
                lastTextSearch = nil
            }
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

    /// Every file in the project (relative paths, ignored files left out),
    /// from the same index the search uses: the Problems scan reads it to
    /// find the YAML and JSON files to check.
    func indexedFiles() async -> [String] {
        await currentIndex().files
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

    /// Matches names in the index, keeps the best `filterLimit`, and lays
    /// them out as a tree. Loose git-ignored files match too, dimmed, as the
    /// tree shows them. With file types (ADR 0023) only files of those
    /// types match; with types alone every such file does, its type
    /// highlighted, up to `typeFilterLimit`.
    nonisolated private static func filter(_ index: FileIndex, query: FileTypeQuery, visibility: FileVisibility) -> [FileRow] {
        var scored: [(path: String, score: Int, positions: [Int])] = []
        let ignored = ignoredFiles(of: query, visibility)
        func consider(_ path: String, isFile: Bool) {
            let name = name(of: path)
            if query.hasTypes && !(isFile && query.accepts(name)) { return }
            let positions: [Int]
            var score = 0
            if query.text.isEmpty {
                positions = query.typePositions(in: name)
            } else {
                guard let match = FuzzyMatch.match(query.text, in: name) else { return }
                positions = match.positions
                score = match.score
            }
            guard ignored.contains(path) || isShown(path, visibility) else { return }
            scored.append((path, score, positions))
        }
        index.files.forEach { consider($0, isFile: true) }
        ignored.forEach { consider($0, isFile: true) }
        if !query.hasTypes { index.folders.forEach { consider($0, isFile: false) } }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path }
        var matches: [String: [Int]] = [:]
        let limit = query.text.isEmpty ? typeFilterLimit : filterLimit
        for item in scored.prefix(limit) { matches[item.path] = item.positions }
        return FileTree.filteredRows(matches: matches, folders: index.folders, ignored: ignored)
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

    /// Collapses every folder in the tree (the root row's Collapse All).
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
    /// root row's Refresh), for changes FSEvents missed, such as on a
    /// network volume.
    func refreshAll() {
        for folder in tree.listedFolders where loads[folder] == nil {
            loads[folder] = Task { await load(folder) }
        }
        index = nil
        onChange?()
        if isGitRepository == true { refreshIgnored() }
        if filterRows != nil || textResult != nil { scheduleFilter(immediately: true) }
    }

    /// Lists `folder` again now, after a file operation, without waiting for
    /// FSEvents.
    func refresh(_ folder: String) {
        guard tree.contains(folder), !tree.needsListing(folder) else { return }
        loads[folder] = Task { await load(folder) }
    }
}
