import AppKit
import MeridianFormats
import SwiftUI

/// The JSON inspector's data: a lazily read `JSONDocument` and the filter.
///
/// It opens a JSON file too large to edit (8 MB and up) in place of the
/// editor, and any JSON tab on View › Inspect JSON. Parsing and filtering
/// run off the main actor; a 50 MB file is one pass over its bytes, and
/// the outline then decodes only the rows that are expanded. It is built
/// to be reused for the OpenTofu state and plan views (Phases 10, 11):
/// the resource inspector shows one resource's object from a state
/// document (`show(_:root:mask:)`), with its sensitive values masked.
@MainActor @Observable
final class JSONInspectorModel {
    /// Which values stay hidden until revealed one by one (tofu's
    /// sensitive values, ADR 0004). Paths are relative to the inspector's root.
    struct Mask: Sendable {
        /// The value at the path is hidden (or something holding it is).
        let isHidden: @Sendable ([OutlinePath.Component]) -> Bool
        /// The value at the path is hidden or holds a hidden value, so its
        /// text can't be copied whole.
        let containsHidden: @Sendable ([OutlinePath.Component]) -> Bool
    }

    enum State {
        case loading
        case ready(JSONDocument)
        /// The JSON doesn't parse: the error and where it is.
        case failed(message: String, line: Int, column: Int)
    }

    private(set) var state = State.loading
    /// Bumped when a new document arrives, so the outline reloads.
    private(set) var revision = 0
    /// Keys and values to look for; empty shows the outline.
    var filter = "" {
        didSet { if filter != oldValue { scheduleFilter() } }
    }
    /// The filter's results, nil while there is no filter.
    private(set) var matches: [JSONMatch]?
    private(set) var isFiltering = false
    /// Set by the outline: expands down to a match and selects it.
    @ObservationIgnored var reveal: ((JSONMatch) -> Void)?
    /// The node the outline starts at; nil for the document's root.
    private(set) var rootNode: JSONNode?
    /// Hidden values, if any; nil shows everything.
    private(set) var mask: Mask?
    /// Hidden values the user revealed, each with everything below it.
    private(set) var revealed: [[OutlinePath.Component]] = []

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var filterTask: Task<Void, Never>?

    var document: JSONDocument? {
        if case .ready(let document) = state { document } else { nil }
    }

    /// Reads and parses a file.
    func load(_ url: URL) {
        start { try Data(contentsOf: url, options: .mappedIfSafe) }
    }

    /// Parses text from the editor (Inspect JSON).
    func load(text: String) {
        start { Data(text.utf8) }
    }

    /// Shows `root` of an already parsed document (a state resource),
    /// hiding what `mask` hides.
    func show(_ document: JSONDocument, root: JSONNode, mask: Mask?) {
        loadTask?.cancel()
        rootNode = root
        self.mask = mask
        revealed = []
        state = .ready(document)
        revision += 1
        scheduleFilter()
    }

    // MARK: Hidden values

    func isRevealed(_ components: [OutlinePath.Component]) -> Bool {
        revealed.contains { components.starts(with: $0) }
    }

    /// The value is hidden and not revealed.
    func isMasked(_ components: [OutlinePath.Component]) -> Bool {
        guard let mask, mask.isHidden(components) else { return false }
        return !isRevealed(components)
    }

    /// Whether Copy Value may copy the value's text.
    func canCopyValue(_ components: [OutlinePath.Component]) -> Bool {
        guard let mask, mask.containsHidden(components) else { return true }
        return isRevealed(components)
    }

    /// Shows one hidden value (and what it holds); only an explicit action
    /// in the outline calls this.
    func revealValue(_ components: [OutlinePath.Component]) {
        if !isRevealed(components) { revealed.append(components) }
    }

    /// Hides a revealed value again.
    func hideValue(_ components: [OutlinePath.Component]) {
        revealed.removeAll { $0.starts(with: components) || components.starts(with: $0) }
    }

    private func start(_ read: @escaping @Sendable () throws -> Data) {
        loadTask?.cancel()
        rootNode = nil
        mask = nil
        if document == nil { state = .loading }
        loadTask = Task { [weak self] in
            let state = await Task.detached(priority: .userInitiated) { () -> State in
                let bytes: [UInt8]
                do {
                    bytes = [UInt8](try read())
                } catch {
                    return .failed(message: error.localizedDescription, line: 1, column: 1)
                }
                do throws(JSONIssue) {
                    return .ready(try JSONDocument(bytes: bytes))
                } catch {
                    let position = JSONDocument.position(of: error, in: bytes)
                    return .failed(message: error.message, line: position.line, column: position.column)
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.state = state
            self.revision += 1
            self.scheduleFilter()
        }
    }

    private func scheduleFilter() {
        filterTask?.cancel()
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let document else {
            matches = nil
            isFiltering = false
            return
        }
        isFiltering = true
        let root = rootNode
        let isHidden = mask?.isHidden ?? { _ in false }
        filterTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let task = Task.detached(priority: .userInitiated) {
                JSONSearch.matches(in: document, root: root, query: query, isHidden: isHidden) { Task.isCancelled }
            }
            let found = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.matches = found
            self.isFiltering = false
        }
    }

    /// A match was chosen: clear the filter and show it in the outline.
    func choose(_ match: JSONMatch) {
        filter = ""
        DispatchQueue.main.async { [weak self] in self?.reveal?(match) }
    }
}

// MARK: - View

/// The inspector: a filter field over the outline (or the filter's
/// matches), flat like the rest of the window.
struct JSONInspectorView: View {
    let model: JSONInspectorModel
    /// The file's size when it opened here because it is large.
    var fileSize: Int?
    /// Puts the caret on a node's line in the editor (Inspect JSON only).
    var showInEditor: ((Int, Int) -> Void)?
    /// The trailing button: Open as Text, or Show Editor.
    var trailing: (title: String, action: () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            header
            PaneStyle.divider.frame(height: 1).editorInset()
            switch model.state {
            case .loading:
                ProgressView("Reading JSON…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message, let line, let column):
                ContentUnavailableView {
                    Label("Can’t Read JSON", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Line \(line), column \(column): \(message)")
                } actions: {
                    if let showInEditor { Button("Show in Editor") { showInEditor(line, column) } }
                }
            case .ready:
                if let matches = model.matches {
                    MatchList(model: model, matches: matches).editorInset()
                } else {
                    JSONOutlineTable(model: model, showInEditor: showInEditor).editorInset()
                }
            }
        }
        .background(PaneStyle.background)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
            TextField("Filter keys, values or paths", text: Binding(get: { model.filter }, set: { model.filter = $0 }))
                .textFieldStyle(.plain)
            if model.isFiltering {
                ProgressView().controlSize(.small)
            } else if let matches = model.matches {
                Text(matches.count >= 1_000 ? "1,000+ matches" : "\(matches.count) matches")
                    .foregroundStyle(.secondary)
            }
            if let fileSize {
                Text(formatByteCount(fileSize)).foregroundStyle(.secondary)
            }
            if let trailing {
                Button(trailing.title, action: trailing.action).buttonStyle(.link)
            }
        }
        .font(PaneStyle.chromeFont(size: 12))
        .editorInset()
        .frame(height: 30)
    }
}

/// The filter's results: path and value, in document order. A click shows
/// the match in the outline.
private struct MatchList: View {
    let model: JSONInspectorModel
    let matches: [JSONMatch]

    var body: some View {
        if matches.isEmpty {
            // Fills the space below the filter bar, so the bar stays put.
            Text("No matching keys or values")
                .font(PaneStyle.chromeFont(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(matches, id: \.self) { match in
                Button {
                    model.choose(match)
                } label: {
                    HStack(spacing: 12) {
                        Text(match.path).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        if let value = match.value {
                            Text(value).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .font(.system(size: 12, design: .monospaced))
        }
    }
}

// MARK: - Outline

/// One row of the outline: a member or element, with its children made
/// only when it is first expanded.
@MainActor
private final class InspectorItem: NSObject {
    let component: OutlinePath.Component
    /// From the inspector's root, for the mask.
    let components: [OutlinePath.Component]
    let node: JSONNode
    let path: String
    /// Where its key starts (its value, for an array element), to show
    /// it in the editor.
    let offset: Int
    /// Its children, made on first expansion.
    private var made: [InspectorItem]?
    /// The number of children, counted once (a scan of its own level).
    private(set) lazy var childCount = node.childCount

    init(_ child: JSONChild, parentPath: String, parentComponents: [OutlinePath.Component]) {
        component = child.pathComponent
        components = parentComponents + [component]
        node = child.node
        offset = child.keyOffset ?? child.node.offset
        path = OutlinePath.appending(component, to: parentPath)
    }

    /// A top-level value that isn't an object or array.
    init(scalar node: JSONNode) {
        component = .key("(value)")
        components = []
        self.node = node
        offset = node.offset
        path = ""
    }

    var children: [InspectorItem] {
        if let made { return made }
        let children = Self.items(of: node, path: path, components: components)
        made = children
        return children
    }

    static func items(of node: JSONNode, path: String, components: [OutlinePath.Component]) -> [InspectorItem] {
        node.children.map { InspectorItem($0, parentPath: path, parentComponents: components) }
    }

    var name: String { OutlinePath.name(of: component) }

    /// A scalar as read, or how many members an object or array has.
    var summary: String {
        switch node.kind {
        case .object: childCount == 1 ? "{ 1 key }" : "{ \(childCount) keys }"
        case .array: childCount == 1 ? "[ 1 item ]" : "[ \(childCount) items ]"
        case .string: "\"" + JSONOutline.previewText(node.stringValue ?? "") + "\""
        default: node.literal
        }
    }
}

extension JSONOutline {
    /// A value cut to one line for the inspector's rows.
    static func previewText(_ value: String) -> String {
        let firstLine = value.prefix(300).prefix { $0 != "\n" }
        return firstLine.count < value.count ? firstLine + "…" : String(firstLine)
    }
}

/// The outline itself: an `NSOutlineView` (ARCHITECTURE: long lists are
/// AppKit), with Key and Value columns, Copy Path / Copy Value in its
/// context menu, and a double-click that shows the node in the editor
/// when there is one.
private struct JSONOutlineTable: NSViewRepresentable {
    let model: JSONInspectorModel
    let showInEditor: ((Int, Int) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = NSOutlineView()
        outline.headerView = nil
        outline.usesAlternatingRowBackgroundColors = false
        outline.backgroundColor = PaneStyle.backgroundColor
        outline.style = .plain
        outline.rowSizeStyle = .custom
        outline.rowHeight = 20
        outline.indentationPerLevel = 14
        outline.autoresizesOutlineColumn = false
        outline.allowsMultipleSelection = false
        for (identifier, width) in [("key", 260.0), ("value", 600.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.width = width
            column.resizingMask = identifier == "value" ? .autoresizingMask : .userResizingMask
            outline.addTableColumn(column)
        }
        outline.outlineTableColumn = outline.tableColumns.first
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.doubleClicked(_:))
        outline.menu = context.coordinator.makeMenu()
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = PaneStyle.backgroundColor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.showInEditor = showInEditor
        coordinator.model = model
        model.reveal = { [weak coordinator] match in coordinator?.reveal(match) }
        if coordinator.revision != model.revision, let document = model.document {
            coordinator.revision = model.revision
            coordinator.setDocument(document, root: model.rootNode)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuItemValidation {
        weak var outline: NSOutlineView?
        weak var model: JSONInspectorModel?
        var showInEditor: ((Int, Int) -> Void)?
        var revision = -1
        private var document: JSONDocument?
        private var roots: [InspectorItem] = []

        func setDocument(_ document: JSONDocument, root: JSONNode?) {
            self.document = document
            let root = root ?? document.root
            roots = root.isContainer
                ? InspectorItem.items(of: root, path: "", components: [])
                : [InspectorItem(scalar: root)]
            outline?.reloadData()
            // A small document opens expanded one level, like a viewer's.
            if roots.count <= 20 { roots.forEach { outline?.expandItem($0) } }
        }

        // MARK: Data source

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let item = item as? InspectorItem else { return roots.count }
            return item.childCount
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let item = item as? InspectorItem else { return roots[index] }
            return item.children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let item = item as? InspectorItem else { return false }
            if model?.isMasked(item.components) == true { return false }
            return item.node.isContainer && item.childCount > 0
        }

        // MARK: Rows

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? InspectorItem, let column = tableColumn else { return nil }
            let identifier = column.identifier
            let cell = (outlineView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView)
                ?? Self.makeCell(identifier)
            let isKey = identifier.rawValue == "key"
            let masked = !isKey && model?.isMasked(item.components) == true
            cell.textField?.stringValue = isKey ? item.name : masked ? "‹sensitive›" : item.summary
            cell.textField?.textColor = isKey ? PaneStyle.textColor
                : masked ? .tertiaryLabelColor : Self.color(for: item.node.kind)
            cell.toolTip = isKey ? item.path : masked ? "Sensitive. Double-click or choose Reveal Value to show it." : nil
            return cell
        }

        private static func makeCell(_ identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        /// Values in the editor's syntax colours.
        @MainActor private static func color(for kind: JSONNode.Kind) -> NSColor {
            switch kind {
            case .string: SyntaxTheme.color(for: .string) ?? .labelColor
            case .number: SyntaxTheme.color(for: .number) ?? .labelColor
            case .bool, .null: SyntaxTheme.color(for: .keyword) ?? .labelColor
            case .object, .array: .secondaryLabelColor
            }
        }

        // MARK: Actions

        func makeMenu() -> NSMenu {
            let menu = NSMenu()
            for (title, action) in [("Copy Path", #selector(copyPath(_:))), ("Copy Value", #selector(copyValue(_:))),
                                    ("Reveal Value", #selector(revealValue(_:))), ("Hide Value", #selector(hideValue(_:))),
                                    ("Show in Editor", #selector(showNode(_:)))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            return menu
        }

        /// The row the menu or double-click is about.
        private var clickedItem: InspectorItem? {
            guard let outline else { return nil }
            let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
            return row >= 0 ? outline.item(atRow: row) as? InspectorItem : nil
        }

        @objc func copyPath(_ sender: Any?) {
            guard let item = clickedItem else { return }
            copy(item.path)
        }

        /// A scalar's value, or an object's or array's JSON text as written.
        @objc func copyValue(_ sender: Any?) {
            guard let item = clickedItem, model?.canCopyValue(item.components) != false else { return }
            copy(item.node.kind == .string ? item.node.stringValue ?? "" : item.node.literal)
        }

        /// Shows one sensitive value (ADR 0004: only ever one at a time, on request).
        @objc func revealValue(_ sender: Any?) {
            guard let item = clickedItem, let model, model.isMasked(item.components) else { return }
            model.revealValue(item.components)
            outline?.reloadItem(item, reloadChildren: true)
        }

        @objc func hideValue(_ sender: Any?) {
            guard let item = clickedItem, let model else { return }
            model.hideValue(item.components)
            outline?.collapseItem(item)
            outline?.reloadItem(item, reloadChildren: true)
        }

        @objc func showNode(_ sender: Any?) {
            guard let item = clickedItem, let document, let showInEditor else { return }
            let position = document.position(of: item.offset)
            showInEditor(position.line, position.column)
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let item = clickedItem, let outline else { return }
            if model?.isMasked(item.components) == true {
                revealValue(sender)
            } else if showInEditor != nil {
                showNode(sender)
            } else if outline.isItemExpanded(item) {
                outline.collapseItem(item)
            } else {
                outline.expandItem(item)
            }
        }

        private func copy(_ text: String) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            let row = clickedItem
            let hasMask = model?.mask != nil
            switch item.action {
            case #selector(showNode(_:)):
                item.isHidden = showInEditor == nil
                return showInEditor != nil && row != nil
            case #selector(copyValue(_:)):
                return row.map { model?.canCopyValue($0.components) != false } ?? false
            case #selector(revealValue(_:)):
                item.isHidden = !hasMask
                return row.map { model?.isMasked($0.components) == true } ?? false
            case #selector(hideValue(_:)):
                item.isHidden = !hasMask
                return row.map { model?.mask?.isHidden($0.components) == true && model?.isRevealed($0.components) == true } ?? false
            default:
                return row != nil
            }
        }

        /// Expands each level down to `match`, then selects and shows it.
        func reveal(_ match: JSONMatch) {
            guard let outline else { return }
            var items = roots
            var found: InspectorItem?
            for component in match.components {
                guard let next = items.first(where: { $0.component == component }) else { break }
                if let found { outline.expandItem(found) }
                found = next
                items = next.node.isContainer ? next.children : []
            }
            guard let found else { return }
            let row = outline.row(forItem: found)
            guard row >= 0 else { return }
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outline.scrollRowToVisible(row)
            outline.window?.makeFirstResponder(outline)
        }
    }
}
