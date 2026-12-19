/// One visible line of the file tree: what the sidebar list draws.
///
/// The tree is shown as a flat list of rows with indentation rather than a
/// nested outline, so the list only ever diffs one array, and the same rows
/// can back SwiftUI's `List` or an `NSOutlineView`/`NSTableView` (ADR 0005).
public struct FileRow: Identifiable, Hashable, Sendable {
    /// The relative path, unique in the tree.
    public var id: String { path }
    public let path: String
    public let name: String
    /// 0 for top-level items.
    public let depth: Int
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let isExpanded: Bool
    /// Git-ignored or excluded; drawn dimmed when Show Ignored Files is on.
    public let isIgnored: Bool
    /// A folder whose listing is in flight.
    public let isLoading: Bool
    /// A file's size in bytes, from its folder's listing (`FileEntry.size`).
    /// Nil for folders.
    public let size: Int64?

    public init(path: String, name: String, depth: Int, isDirectory: Bool, isSymlink: Bool = false,
                isExpanded: Bool = false, isIgnored: Bool = false, isLoading: Bool = false,
                size: Int64? = nil) {
        self.path = path
        self.name = name
        self.depth = depth
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.isExpanded = isExpanded
        self.isIgnored = isIgnored
        self.isLoading = isLoading
        self.size = size
    }
}

/// The project's file tree as far as it has been loaded: which folders are
/// listed, which are expanded, and the rows that results in.
///
/// Folders are listed only when first expanded (ARCHITECTURE §4), so a 10k-file
/// repo costs one root listing at open. A reload of a folder (after FSEvents)
/// replaces its children but keeps the nodes, and so the expansion, of
/// children that still exist. Plain value logic with no I/O, so it is
/// unit-tested directly; `FilesStore` does the listing and calls in here.
public struct FileTree: Sendable {
    /// A known file or folder.
    struct Node: Sendable {
        var entry: FileEntry
        /// Child paths in display order; nil until the folder is listed.
        var children: [String]?
        var isExpanded = false
        var isLoading = false
    }

    private var nodes: [String: Node]
    /// Which entries are shown.
    public var visibility: FileVisibility

    /// An empty tree for the project root; call `setChildren(_:of: "")` with
    /// the root listing.
    public init(visibility: FileVisibility = FileVisibility()) {
        self.visibility = visibility
        nodes = ["": Node(entry: FileEntry(name: "", path: "", isDirectory: true), isExpanded: true)]
    }

    // MARK: Queries

    /// Whether `path` is a folder whose children have not been listed yet.
    public func needsListing(_ path: String) -> Bool {
        guard let node = nodes[path] else { return false }
        return node.entry.isDirectory && node.children == nil
    }

    /// Whether `path` is a listed or known entry.
    public func contains(_ path: String) -> Bool { nodes[path] != nil }

    /// The entry at `path`.
    public func entry(at path: String) -> FileEntry? { nodes[path]?.entry }

    public func isExpanded(_ path: String) -> Bool { nodes[path]?.isExpanded ?? false }

    /// Folders that have been listed, for refreshing after FSEvents.
    public var listedFolders: [String] {
        nodes.compactMap { $0.value.children != nil ? $0.key : nil }
    }

    /// Listed folders at or under `path`.
    public func listedFolders(under path: String) -> [String] {
        listedFolders.filter { path.isEmpty || $0 == path || $0.hasPrefix(path + "/") }
    }

    // MARK: Changes

    /// Records a folder's listing (sorted by `DirectoryReader`). Children
    /// that disappeared are dropped with everything under them; children
    /// that remain keep their own listing and expansion.
    public mutating func setChildren(_ entries: [FileEntry], of path: String) {
        guard var node = nodes[path] else { return }
        let newPaths = Set(entries.map(\.path))
        for old in node.children ?? [] where !newPaths.contains(old) {
            removeSubtree(old)
        }
        for entry in entries {
            if var existing = nodes[entry.path] {
                if existing.entry.isDirectory != entry.isDirectory {
                    // A file became a folder or the reverse: start over.
                    removeSubtree(entry.path)
                    nodes[entry.path] = Node(entry: entry)
                } else {
                    existing.entry = entry
                    nodes[entry.path] = existing
                }
            } else {
                nodes[entry.path] = Node(entry: entry)
            }
        }
        node.children = entries.map(\.path)
        node.isLoading = false
        nodes[path] = node
    }

    /// Expands or collapses a folder. Expanding one that is not listed yet
    /// marks it loading; the caller lists it.
    public mutating func setExpanded(_ path: String, _ expanded: Bool) {
        guard var node = nodes[path], node.entry.isDirectory else { return }
        node.isExpanded = expanded
        if expanded && node.children == nil { node.isLoading = true }
        nodes[path] = node
    }

    /// Collapses every folder but the root (the Files pane's Collapse All).
    /// Listings are kept, so expanding a folder again shows it at once;
    /// a folder still waiting for its first listing forgets that it was
    /// loading, since the caller cancels the listing.
    public mutating func collapseAll() {
        for (path, var node) in nodes where !path.isEmpty && node.isExpanded {
            node.isExpanded = false
            node.isLoading = false
            nodes[path] = node
        }
    }

    /// Clears the loading mark after a failed listing.
    public mutating func listingFailed(_ path: String) {
        guard var node = nodes[path] else { return }
        node.isLoading = false
        node.children = node.children ?? []
        nodes[path] = node
    }

    /// Forgets a folder's listing so the next expansion lists it again.
    public mutating func invalidate(_ path: String) {
        guard var node = nodes[path] else { return }
        for child in node.children ?? [] { removeSubtree(child) }
        node.children = nil
        nodes[path] = node
    }

    private mutating func removeSubtree(_ path: String) {
        guard let node = nodes.removeValue(forKey: path) else { return }
        for child in node.children ?? [] { removeSubtree(child) }
    }

    // MARK: Rows

    /// The visible rows: every shown entry under expanded folders, depth first.
    public func rows() -> [FileRow] {
        var rows: [FileRow] = []
        appendRows(of: "", depth: 0, parentIgnored: false, into: &rows)
        return rows
    }

    private func appendRows(of path: String, depth: Int, parentIgnored: Bool, into rows: inout [FileRow]) {
        guard let children = nodes[path]?.children else { return }
        for childPath in children {
            guard let node = nodes[childPath] else { continue }
            let ignored = visibility.isIgnored(node.entry, parentIgnored: parentIgnored)
            guard visibility.isVisible(node.entry, ignored: ignored, parentIgnored: parentIgnored) else { continue }
            rows.append(FileRow(
                path: childPath,
                name: node.entry.name,
                depth: depth,
                isDirectory: node.entry.isDirectory,
                isSymlink: node.entry.isSymlink,
                isExpanded: node.isExpanded,
                isIgnored: ignored,
                isLoading: node.isLoading,
                size: node.entry.size
            ))
            if node.isExpanded {
                appendRows(of: childPath, depth: depth + 1, parentIgnored: ignored, into: &rows)
            }
        }
    }
}
