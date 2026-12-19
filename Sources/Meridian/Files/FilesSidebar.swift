import AppKit
import MeridianCore
import SwiftUI

/// The Files sidebar mode: the Favorites section over the file tree, and
/// nothing else; searches list what they find in the Power Menu (ADR
/// 0041). Every file operation is a keyboard shortcut or a context-menu
/// item; the only button is the menu button in the pane's title row
/// (`ExplorerMenuButton`, ADR 0040).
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
    @Environment(\.windowEdgeInset) private var edgeInset
    @State private var operationError: String?

    private var context: ActionContext { ActionContext(app: app, project: project) }

    var body: some View {
        dialogs(content)
    }

    private var content: some View {
        tree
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

    private var tree: some View {
        VStack(spacing: 0) {
            if !project.state.favorites.isEmpty {
                favoritesList
                Divider()
            }
            if let error = files.rootError {
                ContentUnavailableView("Can’t Read Folder", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
                .frame(maxHeight: .infinity)
            } else {
                FileTreeTable(
                    rows: files.rows,
                    selection: $files.selection,
                    favorites: Set(project.state.favorites),
                    gitBadges: project.git.badges,
                    wantsFocus: $files.wantsTreeFocus,
                    // The pane's own inset is already outside the tree.
                    trailingInset: edgeInset - PaneStyle.paneInset,
                    actions: treeActions
                )
            }
        }
        // Fill the pane and pin to its top: with no rows the empty-state
        // view alone would leave the stack short, and the pane would centre
        // it.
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
            openPowerMenu: { files.openSearch(typing: $0) },
            menu: { menu(for: $0) }
        )
    }

    private func activate(_ path: String) {
        if !path.isEmpty { project.open(path) }
    }

    /// Right expands a folder; Left collapses it, or moves to the parent
    /// when it is already collapsed (or a file).
    private func setExpanded(_ path: String, _ expanded: Bool) {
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

// MARK: - Explorer menu

/// The menus of the Explorer's title row (ADR 0040), which took over from
/// the tree's root folder row.
@MainActor
enum ExplorerMenu {
    /// The menu button's: New File and New Folder (the File menu's
    /// actions, so they go in the selected folder, or the root when
    /// nothing is selected), then whole-tree actions that have no place on
    /// a single row.
    static func more(_ context: ActionContext) -> [StatusMenuSection] {
        guard let files = context.project?.files else { return [] }
        let reveal = MeridianCommands.revealInFinder
        let create = [MeridianCommands.newFile, MeridianCommands.newFolder].map { action in
            StatusMenuItem(title: action.title(context), detail: action.shortcutDescription,
                           isEnabled: action.enabled(in: context)) { action.perform(context) }
        }
        return [StatusMenuSection(items: create), StatusMenuSection(items: [
            StatusMenuItem(title: "Refresh") { files.refreshAll() },
            StatusMenuItem(title: "Collapse All") { files.collapseAll() },
        ]), StatusMenuSection(items: [
            StatusMenuItem(title: reveal.title(context), isEnabled: reveal.enabled(in: context)) {
                reveal.perform(context)
            },
        ])]
    }

    /// The title row's right-click menu: what acts on the project's root
    /// whatever is selected, also when the rows leave no empty space under
    /// them to right-click.
    static func root(_ context: ActionContext) -> [StatusMenuSection] {
        guard let files = context.project?.files else { return [] }
        let ignored = MeridianCommands.showIgnoredFiles
        return [StatusMenuSection(items: [
            StatusMenuItem(title: "New File in Project Root…") { files.requestNewFile(in: "") },
            StatusMenuItem(title: "New Folder in Project Root…") { files.requestNewFolder(in: "") },
        ]), StatusMenuSection(items: [
            StatusMenuItem(title: ignored.title(context)) { ignored.perform(context) },
        ])]
    }
}

/// The button in the corner of the Explorer's title row that opens
/// `ExplorerMenu.more` under it. It always shows, in the title's colour,
/// so the menu is easy to find.
struct ExplorerMenuButton: View {
    let context: ActionContext

    /// The empty space right of the glyph's longer line in its square,
    /// taken off so the line itself ends at the title row's edge.
    private static let glyphMargin = PaneText.menuIconSize * 1.375 / 16

    var body: some View {
        StatusMenuButton(sections: { ExplorerMenu.more(context) }, dropsDown: true) {
            ModeGlyph.alignLeft.icon(size: PaneText.menuIconSize)
                .contentShape(Rectangle())
                .accessibilityLabel("More Actions")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .padding(.trailing, -Self.glyphMargin)
        .help("More Actions")
    }
}

// MARK: - Rows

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
