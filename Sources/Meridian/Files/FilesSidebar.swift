import AppKit
import MeridianCore
import SwiftUI

/// The Files sidebar mode: the Favorites section over the file tree, and
/// nothing else. The title bar's search field (`SearchField`, ADR 0015)
/// filters the tree by name, or, in its Text scope, replaces the tree with
/// the matching lines (`TextSearchResults`). Every file operation is a
/// keyboard shortcut or a context-menu item; the only button is the
/// root row's menu button (ADR 0006, ADR 0007).
///
/// The tree is an `NSTableView` of flat `FileRow`s (`FileTreeTable`, ADR
/// 0005). Selection is by path, so it survives reloads; selecting previews,
/// double-click or Return opens.
struct FilesSidebar: View {
    @Bindable var project: ProjectModel
    let app: AppModel
    /// The same store as `project.files`, bindable for the selection.
    @Bindable var files: FilesStore

    init(project: ProjectModel, app: AppModel) {
        self.project = project
        self.app = app
        self.files = project.files
    }

    @Environment(\.undoManager) private var undoManager
    @State private var operationError: String?

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some View {
        dialogs(content)
    }

    private var content: some View {
        list
            .onChange(of: files.selection) { _, selection in
                if let selection { project.preview(selection) }
            }
    }

    // MARK: Dialogs

    /// The name prompt, the trash confirmation and the error alert. Split out
    /// of `body` so the type checker copes.
    private func dialogs(_ view: some View) -> some View {
        errorAlert(trashConfirmation(namePrompt(view)))
    }

    private var isConfirmingTrash: Binding<Bool> {
        Binding(get: { files.trashCandidate != nil }, set: { if !$0 { files.trashCandidate = nil } })
    }

    private var hasError: Binding<Bool> {
        Binding(get: { operationError != nil }, set: { if !$0 { operationError = nil } })
    }

    /// The name prompt is a `StatusMenuPopup` above the status bar over the
    /// side pane, in the status bar popups' look (ADR 0022), not a system
    /// alert.
    private func namePrompt(_ view: some View) -> some View {
        view.onChange(of: files.namePrompt?.id, initial: true) { old, _ in
            showNamePrompt(replacing: old)
        }
    }

    /// Opens the popup for the current prompt, or closes it once the prompt
    /// is gone. Its id carries the prompt's, so a new prompt replaces an
    /// open one; closing the old one only clears the prompt it showed.
    private func showNamePrompt(replacing old: String?) {
        guard let prompt = files.namePrompt else {
            if let old { StatusMenuPopup.dismiss(id: NamePromptPopup.popupID(old)) }
            return
        }
        guard let window = project.window else {
            files.namePrompt = nil
            return
        }
        let files = files
        StatusMenuPopup.present(id: NamePromptPopup.popupID(prompt.id), in: window, size: NamePromptPopup.size,
                                onClose: { if files.namePrompt?.id == prompt.id { files.namePrompt = nil } }) {
            NamePromptPopup(prompt: prompt, folder: url(prompt.folder)) { name in
                files.namePrompt = nil
                commit(prompt, name: name)
            } cancel: {
                files.namePrompt = nil
            }
        }
    }

    private func trashConfirmation(_ view: some View) -> some View {
        let name = files.trashCandidate.map { ($0 as NSString).lastPathComponent } ?? ""
        return view.confirmationDialog("Move “\(name)” to the Trash?", isPresented: isConfirmingTrash,
                                       presenting: files.trashCandidate) { (path: String) in
            Button("Move to Trash", role: .destructive) { trash(path) }
            Button("Cancel", role: .cancel) {}
        } message: { (_: String) in
            Text("You can undo this with Edit › Undo, or restore it from the Trash.")
        }
    }

    private func errorAlert(_ view: some View) -> some View {
        view.alert("Couldn’t Complete the Operation", isPresented: hasError) {
            Button("OK") {}
        } message: {
            Text(operationError ?? "")
        }
    }

    // MARK: List

    @ViewBuilder private var list: some View {
        if files.showsTextSearch {
            TextSearchResults(project: project, files: files)
        } else if CommandPalette.stateQuery(files.palette) != nil {
            StateSearchResults(tofu: project.tofu)
        } else {
            tree
        }
    }

    private var tree: some View {
        VStack(spacing: 0) {
            if !project.state.favorites.isEmpty && files.filterRows == nil {
                favoritesList
                Divider()
            }
            RootFolderRow(name: project.ref.name, path: project.ref.displayPath, menu: menu(for: ""),
                          context: context, moreMenu: rootMoreMenu)
            if let error = files.rootError {
                ContentUnavailableView("Can’t Read Folder", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
                .frame(maxHeight: .infinity)
            } else if files.filterRows?.isEmpty == true {
                ContentUnavailableView(files.isIndexing ? "Searching…" : "No Matches",
                                       systemImage: "line.3.horizontal.decrease")
                .frame(maxHeight: .infinity)
            } else {
                FileTreeTable(
                    rows: files.displayedRows,
                    selection: $files.selection,
                    favorites: Set(project.state.favorites),
                    gitBadges: project.git.badges,
                    focusRequest: files.treeFocusRequest,
                    actions: treeActions
                )
            }
        }
        // Fill the pane and pin to its top: with no rows the empty-state
        // view alone would leave the stack short, and the pane would centre
        // it, dropping the root row halfway down.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The Favorites section: a short list above the tree, reordered by
    /// dragging. Selecting one reveals it in the tree.
    private var favoritesList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Favorites")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 4)
            List(selection: Binding<String?>(
                get: { nil },
                set: { path in if let path { Task { await files.reveal(path) } } }
            )) {
                ForEach(project.state.favorites, id: \.self) { path in
                    FavoriteRow(path: path, isDirectory: files.entry(at: path)?.isDirectory)
                        .popupContextMenu {
                            [StatusMenuSection(items: [
                                StatusMenuItem(title: "Remove from Favorites") { project.toggleFavorite(path) },
                            ])]
                        }
                }
                .onMove { project.state.favorites.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.sidebar)
            .scrollDisabled(project.state.favorites.count <= 6)
            .frame(height: min(CGFloat(project.state.favorites.count), 6) * 26 + 10)
        }
    }

    private var treeActions: FileTreeActions {
        FileTreeActions(
            toggle: { files.toggle($0) },
            setExpanded: { path, expanded in setExpanded(path, expanded) },
            activate: { activate($0) },
            fileURL: { url($0) },
            selectParent: { files.selectParent() },
            trash: { files.requestTrash($0) },
            menu: { menu(for: $0) }
        )
    }

    private func activate(_ path: String) {
        if path.isEmpty { return }
        if files.isDirectory(path) {
            if files.entry(at: path) != nil { files.toggle(path) } else { Task { await files.reveal(path) } }
        } else if files.entry(at: path) == nil {
            // A filter result not loaded in the tree yet: reveal it first.
            Task {
                await files.reveal(path)
                project.open(path)
            }
        } else {
            project.open(path)
        }
    }

    /// Right expands a folder; Left collapses it, or moves to the parent
    /// when it is already collapsed (or a file).
    private func setExpanded(_ path: String, _ expanded: Bool) {
        guard files.filterRows == nil else { return }
        let isFolder = files.entry(at: path)?.isDirectory == true
        if isFolder && files.isExpanded(path) != expanded {
            files.setExpanded(path, expanded)
        } else if !expanded {
            files.selectParent()
        }
    }

    // MARK: Context menu

    /// The tree's context menu for `path` ("" is the empty area below the
    /// rows, which acts on the project root).
    private func menu(for path: String) -> [FileMenuItem] {
        let isFolder = path.isEmpty || files.isDirectory(path)
        var items: [FileMenuItem] = []
        if !path.isEmpty {
            if !isFolder {
                items += [
                    .action("Open") { activate(path) },
                    .action("Open in Preview") { project.preview(path) },
                    .separator,
                ]
            }
            items += [
                .action("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url(path)]) },
                .action("Copy Path") { copy(url(path).path) },
                .action("Copy Relative Path") { copy(path) },
                .action(MeridianCommands.openInTerminalHere.title(context),
                        isEnabled: MeridianCommands.openInTerminalHere.enabled(in: context)) {
                    MeridianCommands.openInTerminalHere.perform(context)
                },
                .separator,
                .action(project.isFavorite(path) ? "Remove from Favorites" : "Add to Favorites") {
                    project.toggleFavorite(path)
                },
                .separator,
            ]
        }
        let folder = isFolder ? path : FileEntry.parent(of: path)
        items += [
            .action("New File…", shortcut: .init("n")) { files.requestNewFile(in: folder) },
            .action("New Folder…", shortcut: .init("n", [.command, .shift])) { files.requestNewFolder(in: folder) },
        ]
        if !path.isEmpty {
            items += [
                .separator,
                .action("Rename…", shortcut: .init("r")) { files.requestRename(path) },
                .action("Move to Trash…", isDestructive: true, shortcut: .init("\u{8}")) { files.requestTrash(path) },
            ]
        }
        items += [
            .separator,
            .action(MeridianCommands.showIgnoredFiles.title(context)) {
                MeridianCommands.showIgnoredFiles.perform(context)
            },
        ]
        return items
    }

    /// The root row's menu: New File and New Folder (the File
    /// menu's actions, so they go in the selected folder, or the root when
    /// nothing is selected), then whole-tree actions that have no place on
    /// a single row.
    private func rootMoreMenu() -> [StatusMenuSection] {
        let reveal = MeridianCommands.revealInFinder
        let create = [MeridianCommands.newFile, MeridianCommands.newFolder].map { action in
            StatusMenuItem(title: action.title(context), detail: action.shortcutDescription,
                           isEnabled: action.enabled(in: context)) { action.perform(context) }
        }
        return [StatusMenuSection(items: create), StatusMenuSection(items: [
            StatusMenuItem(title: "Refresh") { files.refreshAll() },
            StatusMenuItem(title: "Collapse All", isEnabled: files.filterRows == nil) { files.collapseAll() },
        ]), StatusMenuSection(items: [
            StatusMenuItem(title: reveal.title(context), isEnabled: reveal.enabled(in: context)) {
                reveal.perform(context)
            },
        ])]
    }

    // MARK: Operations

    private func url(_ path: String) -> URL {
        path.isEmpty ? project.ref.url : project.ref.url.appendingPathComponent(path)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Carries out a confirmed name prompt and registers its undo.
    private func commit(_ prompt: FileNamePrompt, name: String) {
        let folder = prompt.folder
        if case .rename(let path) = prompt, name == (path as NSString).lastPathComponent { return }
        if let problem = FileOperations.validate(name, in: url(folder)) {
            operationError = problem.message
            return
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let newPath = FileEntry.join(folder, trimmed)
        do {
            switch prompt {
            case .newFile:
                let created = try FileOperations.createFile(named: trimmed, in: url(folder))
                registerUndo("New File") { _ = try? FileOperations.trash(created) }
                project.open(newPath)
            case .newFolder:
                let created = try FileOperations.createFolder(named: trimmed, in: url(folder))
                registerUndo("New Folder") { _ = try? FileOperations.trash(created) }
            case .rename(let path):
                let renamed = try FileOperations.rename(url(path), to: trimmed)
                project.editor.renamed(from: path, to: newPath)
                if let index = project.state.favorites.firstIndex(of: path) { project.state.favorites[index] = newPath }
                let original = (path as NSString).lastPathComponent
                registerUndo("Rename") {
                    _ = try? FileOperations.rename(renamed, to: original)
                    project.editor.renamed(from: newPath, to: path)
                    project.files.refresh(folder)
                }
            }
            files.refresh(folder)
            if !(prompt.isRename) { Task { await files.reveal(newPath) } } else { files.selection = newPath }
        } catch {
            operationError = error.localizedDescription
        }
    }

    private func trash(_ path: String) {
        let original = url(path)
        do {
            let trashed = try FileOperations.trash(original)
            project.editor.removed(path)
            project.state.favorites.removeAll { $0 == path || $0.hasPrefix(path + "/") }
            files.refresh(FileEntry.parent(of: path))
            if let trashed {
                registerUndo("Move to Trash") {
                    try? FileOperations.restore(trashed, to: original)
                    project.files.refresh(FileEntry.parent(of: path))
                }
            }
        } catch {
            operationError = error.localizedDescription
        }
    }

    private func registerUndo(_ name: String, _ undo: @escaping @MainActor () -> Void) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: project) { _ in
            MainActor.assumeIsolated { undo() }
        }
        undoManager.setActionName(name)
    }
}

// MARK: - Rows

/// The folder the window opened, at the top of the tree: an open folder
/// and its name, set like a tree row at depth zero so the tree reads as
/// its contents (VS Code names the root the same way). It stays put while
/// the tree scrolls under it. Its context menu is the one for the empty
/// space below the rows, which acts on the project root.
///
/// At its right end a menu button (`ModeGlyph.alignLeft`) opens a menu of New File, New Folder,
/// Refresh, Collapse All and Reveal in Finder, as in VS Code's explorer
/// header. It always shows, in the name's colour, so the menu is easy to
/// find.
private struct RootFolderRow: View {
    let name: String
    /// The full path, for the tooltip.
    let path: String
    let menu: [FileMenuItem]
    let context: ActionContext
    /// Built when the menu opens, so its rows are current.
    let moreMenu: @MainActor () -> [StatusMenuSection]

    private static let menuIconSize: CGFloat = 16
    /// Space after the menu button, so it sits centred under the panel
    /// button at the pane's top right (`PaneHeader`), which is a larger
    /// square set `TitleBar.controlsPadding` in from the edge.
    private static let menuTrailingPadding = TitleBar.controlsPadding + (TitleBar.iconSize - menuIconSize) / 2

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: FileIcon.image(for: name, isDirectory: true, isExpanded: true))
                .resizable()
                .scaledToFit()
                .frame(width: FileIcon.size, height: FileIcon.size)
            Text(name)
                .font(PaneStyle.chromeFont(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            moreButton
        }
        // Where a depth-zero row's chevron starts, so the icon sits over
        // the top-level rows' chevrons.
        .padding(.leading, FileCellView.inset)
        .padding(.trailing, Self.menuTrailingPadding)
        .frame(height: 24)
        .frame(maxWidth: .infinity)
        .background(hovering ? PaneStyle.hover : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(path)
        .popupContextMenu {
            var sections: [StatusMenuSection] = []
            var items: [StatusMenuItem] = []
            for item in menu + [.separator] {
                switch item {
                case .separator:
                    if !items.isEmpty { sections.append(StatusMenuSection(items: items)) }
                    items = []
                case .action(let title, let isEnabled, let isDestructive, _, let perform):
                    items.append(StatusMenuItem(title: title, isEnabled: isEnabled, isDestructive: isDestructive,
                                                key: "\(items.count):\(title)") { perform() })
                }
            }
            return sections
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    /// The menu button that opens `moreMenu` under it.
    private var moreButton: some View {
        StatusMenuButton(sections: moreMenu, dropsDown: true) {
            ModeGlyph.alignLeft.icon(size: Self.menuIconSize)
                .contentShape(Rectangle())
                .accessibilityLabel("More Actions")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .help("More Actions")
    }
}

/// A row in the Favorites section.
private struct FavoriteRow: View {
    let path: String
    /// Nil when the item isn't loaded in the tree yet.
    let isDirectory: Bool?

    var body: some View {
        Label {
            Text((path as NSString).lastPathComponent)
                .lineLimit(1)
                .help(path)
        } icon: {
            FileIconView(name: (path as NSString).lastPathComponent, isDirectory: isDirectory == true)
        }
    }
}

// MARK: - Name prompts

/// A file operation waiting for a name: New File, New Folder or Rename.
enum FileNamePrompt: Identifiable {
    case newFile(in: String)
    case newFolder(in: String)
    case rename(String)

    var id: String {
        switch self {
        case .newFile(let folder): "file:" + folder
        case .newFolder(let folder): "folder:" + folder
        case .rename(let path): "rename:" + path
        }
    }

    var title: String {
        switch self {
        case .newFile: "New File"
        case .newFolder: "New Folder"
        case .rename: "Rename"
        }
    }

    var message: String {
        switch self {
        case .newFile(let folder), .newFolder(let folder):
            folder.isEmpty ? "In the project root." : "In \(folder)."
        case .rename(let path):
            "Rename \(path)."
        }
    }

    /// The folder the new name lives in.
    var folder: String {
        switch self {
        case .newFile(let folder), .newFolder(let folder): folder
        case .rename(let path): FileEntry.parent(of: path)
        }
    }

    var initialName: String {
        if case .rename(let path) = self { return (path as NSString).lastPathComponent }
        return ""
    }

    var isRename: Bool {
        if case .rename = self { return true }
        return false
    }
}

/// The name prompt's popup: a title row, where the item goes, the name
/// field, and Cancel and Create (or Rename) at the foot, in the status bar
/// popups' look (ADR 0022) like the Plan popup. A name that can't be used
/// says why under the field and disables the main button, so the prompt
/// stays open to fix it rather than ending in an error alert. Return
/// confirms; Escape or a click outside cancels.
private struct NamePromptPopup: View {
    static let size = NSSize(width: 360, height: 150)

    /// The popup's id for a prompt's id.
    static func popupID(_ promptID: String) -> String { "file-name:" + promptID }

    let prompt: FileNamePrompt
    /// The folder the name goes in, to check the name against.
    let folder: URL
    let commit: (String) -> Void
    let cancel: () -> Void

    @State private var name: String
    @FocusState private var fieldFocused: Bool

    init(prompt: FileNamePrompt, folder: URL, commit: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        self.prompt = prompt
        self.folder = folder
        self.commit = commit
        self.cancel = cancel
        _name = State(initialValue: prompt.initialName)
    }

    /// Why the name can't be used; nil for a rename that keeps the name
    /// (confirming it just closes the popup).
    private var problem: FileOperations.NameProblem? {
        if prompt.isRename, name.trimmingCharacters(in: .whitespaces) == prompt.initialName { return nil }
        return FileOperations.validate(name, in: folder)
    }

    private var symbol: String {
        switch prompt {
        case .newFile: "doc.badge.plus"
        case .newFolder: "folder.badge.plus"
        case .rename: "pencil"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(prompt.title).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            Hairline(color: PaneStyle.divider)
            VStack(alignment: .leading, spacing: 6) {
                Text(prompt.message)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .onSubmit(confirm)
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 3).fill(PaneStyle.hover))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(PaneStyle.separator, lineWidth: 1))
                Text(problem.flatMap { $0 == .empty ? nil : $0.message } ?? " ")
                    .foregroundStyle(Color(nsColor: Ayu.error.color))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Spacer(minLength: 0)
            Hairline(color: PaneStyle.divider)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel", action: cancel)
                    .buttonStyle(PopupButtonStyle())
                Button(prompt.isRename ? "Rename" : "Create", action: confirm)
                    .buttonStyle(PopupButtonStyle(isProminent: true))
                    .disabled(problem != nil)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
        }
        .onAppear { DispatchQueue.main.async { fieldFocused = true } }
    }

    private func confirm() {
        guard problem == nil else { return }
        commit(name)
    }
}

// MARK: - Text search results

/// The Text scope's results, in the tree's place: a summary line, then each
/// file with its matching lines under it, the matches highlighted. Clicking
/// a line opens the file with the caret on the match. While the replace
/// row is open (ADR 0027) each match shows struck through with its
/// replacement after it, and hovering a line or a file offers to replace
/// just there. At most
/// `TextSearch.matchLimit` lines, so a lazy SwiftUI stack is enough here;
/// the 10k-row lists of ADR 0005 stay in AppKit.
private struct TextSearchResults: View {
    let project: ProjectModel
    let files: FilesStore

    var body: some View {
        VStack(spacing: 0) {
            if let notice = files.replaceNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
            }
            results
                .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var results: some View {
        if let error = files.textSearchError {
            ContentUnavailableView(error, systemImage: "exclamationmark.magnifyingglass")
        } else if let result = files.textResult {
            if result.files.isEmpty {
                ContentUnavailableView(files.isSearchingText ? "Searching…" : "No Matches",
                                       systemImage: "text.magnifyingglass")
            } else {
                list(result)
            }
        } else {
            ContentUnavailableView("Searching…", systemImage: "text.magnifyingglass")
        }
    }

    /// The compiled query and replacement template while the replace row
    /// is open, for the rows' previews.
    private var replacing: MatchRow.Replacing? {
        guard files.showsReplace, let search = files.lastTextSearch,
              let expression = try? search.query.expression() else { return nil }
        return MatchRow.Replacing(expression: expression, template: search.query.template(for: files.replacement))
    }

    private func list(_ result: TextSearch.Result) -> some View {
        let replacing = replacing
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(Self.summary(result))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                ForEach(result.files) { file in
                    FileHeader(file: file, replace: replacing == nil ? nil : { project.replace(.file(file.path)) })
                    ForEach(file.matches, id: \.line) { match in
                        MatchRow(match: match, replacing: replacing,
                                 open: { project.open(file.path, line: match.line, column: match.column) },
                                 replace: { project.replace(.line(file.path, match.line)) })
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }

    private static func summary(_ result: TextSearch.Result) -> String {
        let fileCount = result.files.count
        let files = "\(fileCount) \(fileCount == 1 ? "file" : "files")"
        if result.isTruncated { return "First \(result.matchCount.formatted()) matches, in \(files)" }
        return "\(result.matchCount) \(result.matchCount == 1 ? "match" : "matches") in \(files)"
    }
}

/// A file in the results: its icon and name, its folder dimmed, and how
/// many lines matched.
private struct FileHeader: View {
    let file: TextSearch.FileMatches
    /// Replaces the file's matches; nil while the replace row is closed.
    let replace: (() -> Void)?

    @State private var hovering = false

    var body: some View {
        let name = (file.path as NSString).lastPathComponent
        let folder = (file.path as NSString).deletingLastPathComponent
        HStack(spacing: 5) {
            FileIconView(name: name)
            Text(name).lineLimit(1)
            if !folder.isEmpty {
                Text(folder)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if hovering, let replace {
                ReplaceButton(label: "Replace in File", action: replace)
            } else {
                Text("\(file.matches.count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 12)
        .frame(height: 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(file.path)
    }
}

/// One matching line: its number and the line, the matches on the
/// selected-tab wash. Highlights on hover, as tree rows do.
private struct MatchRow: View {
    /// What the replace row would do to the line.
    struct Replacing {
        let expression: NSRegularExpression
        let template: String
    }

    let match: TextSearch.Match
    /// Set while the replace row is open.
    let replacing: Replacing?
    let open: () -> Void
    /// Replaces the line's matches.
    let replace: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(match.line)")
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .frame(minWidth: 28, alignment: .trailing)
                Text(replacing.map { Self.replaced(match, $0) } ?? Self.highlighted(match))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(PaneStyle.chromeFont(size: 11))
            .padding(.leading, 18)
            .padding(.trailing, hovering && replacing != nil ? 32 : 12)
            .frame(height: 22)
            .background(hovering ? PaneStyle.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if hovering, replacing != nil {
                ReplaceButton(label: "Replace", action: replace)
                    .padding(.trailing, 12)
            }
        }
        .onHover { hovering = $0 }
    }

    /// The preview with each match struck through on the removed colour
    /// and what it becomes after it on the added colour, as a diff shows.
    private static func replaced(_ match: TextSearch.Match, _ replacing: Replacing) -> AttributedString {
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
                added.foregroundColor = .primary
                text += added
            }
        }
        return text
    }

    /// The preview with each match on the accent wash.
    private static func highlighted(_ match: TextSearch.Match) -> AttributedString {
        var text = AttributedString(match.preview)
        let utf16 = match.preview.utf16
        for range in match.ranges {
            guard let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound, limitedBy: utf16.endIndex),
                  let upper = utf16.index(utf16.startIndex, offsetBy: range.upperBound, limitedBy: utf16.endIndex),
                  let start = AttributedString.Index(lower, within: text),
                  let end = AttributedString.Index(upper, within: text) else { continue }
            text[start..<end].backgroundColor = PaneStyle.accent.opacity(0.3)
            text[start..<end].foregroundColor = .primary
        }
        return text
    }
}

/// The small replace icon on a hovered result row or file header.
private struct ReplaceButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.2.squarepath")
                .resizable()
                .scaledToFit()
                .frame(width: 12, height: 12)
                .foregroundStyle(PaneStyle.accent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}
