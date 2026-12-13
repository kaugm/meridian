import Foundation
import MeridianCore

/// The editor area's tabs for one window.
///
/// Phase 02 opens files read-only, with the preview-tab behavior from
/// REQUIREMENTS (Files): a single click shows a file in the *preview tab*
/// (italic title), which the next single click replaces; double-click,
/// Return or Open makes a tab permanent. Phase 03 turns tabs into editable
/// buffers.
@MainActor
@Observable
final class EditorStore {
    /// One open file.
    struct Tab: Identifiable, Equatable {
        /// The file's path relative to the project.
        let path: String
        /// Replaced by the next preview; shown in italics.
        var isPreview: Bool
        /// Nil while loading.
        var content: FilePreview?

        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    /// The project folder.
    let root: URL
    private(set) var tabs: [Tab] = []
    /// The path of the frontmost tab.
    var selectedPath: String?

    init(root: URL) {
        self.root = root
    }

    /// The frontmost tab.
    var selectedTab: Tab? {
        tabs.first { $0.path == selectedPath }
    }

    // MARK: Opening

    /// Shows `path` in the preview tab: selects its tab if already open,
    /// otherwise replaces the current preview tab (or adds one).
    func preview(_ path: String) {
        if tabs.contains(where: { $0.path == path }) {
            selectedPath = path
            return
        }
        let tab = Tab(path: path, isPreview: true)
        if let index = tabs.firstIndex(where: \.isPreview) {
            tabs[index] = tab
        } else {
            tabs.append(tab)
        }
        selectedPath = path
        load(path, limit: FilePreview.defaultLimit)
    }

    /// Opens `path` as a permanent tab, promoting its preview tab if it has one.
    func open(_ path: String) {
        if let index = tabs.firstIndex(where: { $0.path == path }) {
            tabs[index].isPreview = false
            selectedPath = path
            return
        }
        tabs.append(Tab(path: path, isPreview: false))
        selectedPath = path
        load(path, limit: FilePreview.defaultLimit)
    }

    /// Closes a tab and selects its neighbor.
    func close(_ path: String) {
        guard let index = tabs.firstIndex(where: { $0.path == path }) else { return }
        tabs.remove(at: index)
        if selectedPath == path {
            selectedPath = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].path
        }
    }

    /// Reads all of a truncated file ("Open full file").
    func loadFull(_ path: String) {
        load(path, limit: FilePreview.fullLimit)
    }

    /// Follows a rename in the tree: open tabs for the old path move along.
    func renamed(from old: String, to new: String) {
        for index in tabs.indices {
            let path = tabs[index].path
            if path == old || path.hasPrefix(old + "/") {
                let moved = new + path.dropFirst(old.count)
                tabs[index] = Tab(path: moved, isPreview: tabs[index].isPreview, content: tabs[index].content)
                if selectedPath == path { selectedPath = moved }
            }
        }
    }

    /// Closes tabs for files that were deleted.
    func removed(_ path: String) {
        for tab in tabs where tab.path == path || tab.path.hasPrefix(path + "/") { close(tab.path) }
    }

    private func load(_ path: String, limit: Int) {
        let url = root.appendingPathComponent(path)
        Task {
            let content = await Task.detached(priority: .userInitiated) { FilePreview.load(url, limit: limit) }.value
            guard let index = tabs.firstIndex(where: { $0.path == path }) else { return }
            tabs[index].content = content
        }
    }
}
