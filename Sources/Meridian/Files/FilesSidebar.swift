import AppKit
import MeridianCore
import SwiftUI

/// The Files sidebar mode: the Favorites section over the file tree, and
/// nothing else. The pane's title row ("Explorer") holds the filter's
/// magnifying glass, which expands into `FileFilterField`; every file
/// operation is a keyboard shortcut or a context-menu item, so the tree
/// carries no buttons (ADR 0006, ADR 0007).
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

    private var isPrompting: Binding<Bool> {
        Binding(get: { files.namePrompt != nil }, set: { if !$0 { files.namePrompt = nil } })
    }

    private var isConfirmingTrash: Binding<Bool> {
        Binding(get: { files.trashCandidate != nil }, set: { if !$0 { files.trashCandidate = nil } })
    }

    private var hasError: Binding<Bool> {
        Binding(get: { operationError != nil }, set: { if !$0 { operationError = nil } })
    }

    private func namePrompt(_ view: some View) -> some View {
        view.alert(files.namePrompt?.title ?? "", isPresented: isPrompting, presenting: files.namePrompt) { (current: FileNamePrompt) in
            NamePromptFields(prompt: current) { name in commit(current, name: name) }
        } message: { (current: FileNamePrompt) in
            Text(current.message)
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

    private var list: some View {
        VStack(spacing: 0) {
            if !project.state.favorites.isEmpty && files.filterRows == nil {
                favoritesList
                Divider()
            }
            if let error = files.rootError {
                ContentUnavailableView("Can’t Read Folder", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else if files.filterRows?.isEmpty == true {
                ContentUnavailableView(files.isIndexing ? "Searching…" : "No Matches",
                                       systemImage: "line.3.horizontal.decrease")
            } else {
                FileTreeTable(
                    rows: files.displayedRows,
                    selection: $files.selection,
                    favorites: Set(project.state.favorites),
                    focusRequest: files.treeFocusRequest,
                    actions: treeActions
                )
            }
        }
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
                        .contextMenu {
                            Button("Remove from Favorites") { project.toggleFavorite(path) }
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

/// The text field and buttons inside a name prompt's alert.
private struct NamePromptFields: View {
    let prompt: FileNamePrompt
    let commit: (String) -> Void
    @State private var name: String

    init(prompt: FileNamePrompt, commit: @escaping (String) -> Void) {
        self.prompt = prompt
        self.commit = commit
        _name = State(initialValue: prompt.initialName)
    }

    var body: some View {
        TextField("Name", text: $name)
        Button(prompt.isRename ? "Rename" : "Create") { commit(name) }
        Button("Cancel", role: .cancel) {}
    }
}
