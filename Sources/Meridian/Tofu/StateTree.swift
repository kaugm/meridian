import AppKit
import MeridianCore
import MeridianTofu
import SwiftUI

/// One line under the OpenTofu pane's workspace and profile (ADR 0040):
/// the Resources heading and tree, a blank line, then the Outputs heading
/// and list, all in one table so they scroll together.
enum StateTreeRow: Hashable {
    /// A heading and what follows it in brackets.
    case heading(String, count: String?)
    case item(TofuStateRow)
    case output(TofuStateOutput)
    /// A muted line in place of rows there are none of.
    case note(String)
    case blank

    /// Every line for `state`, with the modules and resources in
    /// `expanded` open.
    static func rows(of state: TofuState, expanded: Set<String>) -> [StateTreeRow] {
        var rows: [StateTreeRow] = [.heading("Resources", count: "\(state.managedCount.formatted()) managed")]
        if state.isEmpty {
            rows.append(.note("This workspace tracks no resources."))
        } else {
            rows += TofuStateRows.rows(of: state, expanded: expanded).map(StateTreeRow.item)
        }
        rows.append(.blank)
        switch state.source {
        case .json:
            rows.append(.heading("Outputs", count: state.outputs.count.formatted()))
            rows += state.outputs.map(StateTreeRow.output)
        case .addresses:
            rows.append(.heading("Outputs", count: nil))
            rows.append(.note("Not available from tofu state list."))
        }
        return rows
    }
}

/// The state in an `NSTableView` of flat rows that looks and works like
/// the Files tree (ADR 0005, ADR 0040): modules and resources have a caret
/// that expands them, a module to its contents and a resource to its id
/// and main attributes. Selecting a resource shows it in the editor area.
/// The context menu copies the row's address or value or the `tofu state
/// show` command, opens that command in a terminal, then lists the pane's
/// OpenTofu actions: the table's own menu hides the pane's, so Plan… and
/// Validate must be reachable from a row too.
struct StateTree: NSViewRepresentable {
    let tofu: TofuStore
    let root: TofuRoot
    let state: TofuState
    /// When the state was read, for the Resources heading's tooltip.
    let date: Date
    /// The addresses of the expanded modules and resources.
    let expanded: Set<String>
    /// The resource of this root shown in the editor area, if any.
    let detailAddress: String?
    /// For the pane's actions in the menu.
    let actions: ActionContext

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = HoverTableView()
        table.style = .plain
        table.headerView = nil
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.focusRingType = .none
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        table.onKey = { [weak coordinator = context.coordinator] in coordinator?.handleKey($0) ?? false }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        context.coordinator.table = table
        context.coordinator.update(self)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: HoverTableView?
        private var view: StateTree?
        private var rows: [StateTreeRow] = []
        /// The selected module or resource, by address, so the selection
        /// survives rows coming and going.
        private var selectedID: String?
        /// The resource last seen in the editor area, to follow it when
        /// another one opens or it closes.
        private var detailAddress: String?
        /// Set while the table's selection is changed from code.
        private var applyingSelection = false
        /// Keeps menu actions alive while the menu is open.
        private var menuTargets: [MenuTarget] = []

        static let rowHeight: CGFloat = 24

        /// Brings the table up to date, touching only the changed span, as
        /// `FileTreeTable` does.
        func update(_ view: StateTree) {
            let stateChanged = self.view?.state !== view.state
            self.view = view
            guard let table else { return }
            let old = rows
            let new = StateTreeRow.rows(of: view.state, expanded: view.expanded)
            rows = new
            applyingSelection = true
            if stateChanged {
                // Rows hold indices into the state: equal ones may now
                // stand for something else.
                table.reloadData()
            } else if old != new {
                var prefix = 0
                let shorter = min(old.count, new.count)
                while prefix < shorter && old[prefix] == new[prefix] { prefix += 1 }
                var suffix = 0
                while suffix < shorter - prefix && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
                let removed = prefix..<(old.count - suffix)
                let inserted = prefix..<(new.count - suffix)
                table.beginUpdates()
                if !removed.isEmpty { table.removeRows(at: IndexSet(integersIn: removed), withAnimation: []) }
                if !inserted.isEmpty { table.insertRows(at: IndexSet(integersIn: inserted), withAnimation: []) }
                table.endUpdates()
            }
            if view.detailAddress != detailAddress {
                detailAddress = view.detailAddress
                selectedID = detailAddress
            }
            syncSelection()
            if view.tofu.wantsTreeFocus {
                // Later, as a table just made isn't in its window yet.
                DispatchQueue.main.async { [weak table, tofu = view.tofu] in
                    guard tofu.wantsTreeFocus, let table, let window = table.window else { return }
                    tofu.wantsTreeFocus = false
                    window.makeFirstResponder(table)
                }
            }
            applyingSelection = false
            table.updateHover()
        }

        private func syncSelection() {
            guard let table else { return }
            let index = selectedID.flatMap { id in rows.firstIndex { $0.treeRow?.id == id } }
            if let index {
                if table.selectedRow != index { table.selectRowIndexes([index], byExtendingSelection: false) }
            } else if table.selectedRow >= 0 {
                table.deselectAll(nil)
            }
        }

        // MARK: Data source and delegate

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let view else { return nil }
            let cell = tableView.makeView(withIdentifier: StateTreeCell.identifier, owner: nil)
                as? StateTreeCell ?? StateTreeCell()
            cell.configure(rows[row], state: view.state, date: view.date) { [weak self] id in self?.toggle(id) }
            return cell
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            rows[row].treeRow == nil ? PaneText.lineHeight : Self.rowHeight
        }

        /// Only modules and resources; attributes and outputs are for reading.
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            switch rows[row].treeRow?.content {
            case .module, .resource: true
            case .fact, nil: false
            }
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            FileRowView()
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applyingSelection, let table, let view else { return }
            selectedID = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].treeRow?.id : nil
            guard let resource = resource(at: table.selectedRow) else { return }
            let detail = view.tofu.detail
            if detail?.resource.address != resource.address || detail?.root.path != view.root.path {
                view.tofu.showResource(resource, in: view.root)
            }
        }

        private func resource(at row: Int) -> TofuStateResource? {
            guard let view, rows.indices.contains(row),
                  case .resource(let index)? = rows[row].treeRow?.content else { return nil }
            return view.state.resources[index]
        }

        // MARK: Expanding

        private func toggle(_ id: String) {
            guard let view else { return }
            view.tofu.setExpanded(id, !view.tofu.expandedRows(in: view.root).contains(id), in: view.root)
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            guard rows.indices.contains(sender.clickedRow), let item = rows[sender.clickedRow].treeRow,
                  item.isExpandable else { return }
            toggle(item.id)
        }

        /// The Files tree's keys: Right expands, Left collapses or goes to
        /// the parent, Return and Space flip the row.
        func handleKey(_ event: NSEvent) -> Bool {
            if let view, let mode = PowerMenu.mode(for: event) {
                view.tofu.openPowerMenu(mode)
                return true
            }
            guard let table, let view, rows.indices.contains(table.selectedRow),
                  let item = rows[table.selectedRow].treeRow else { return false }
            switch event.keyCode {
            case 36, 76, 49: // Return, Enter, Space
                if item.isExpandable { toggle(item.id) }
            case 124: // Right
                if item.isExpandable && !item.isExpanded { view.tofu.setExpanded(item.id, true, in: view.root) }
            case 123: // Left
                if item.isExpanded {
                    view.tofu.setExpanded(item.id, false, in: view.root)
                } else if let parent = rows[..<table.selectedRow].lastIndex(where: {
                    ($0.treeRow?.depth ?? .max) < item.depth
                }) {
                    table.selectRowIndexes([parent], byExtendingSelection: false)
                    table.scrollRowToVisible(parent)
                }
            default:
                return false
            }
            return true
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menuTargets.removeAll()
            menu.autoenablesItems = false
            guard let table, let view else { return }
            let tofu = view.tofu
            if rows.indices.contains(table.clickedRow) {
                switch rows[table.clickedRow] {
                case .item(let item):
                    switch item.content {
                    case .module:
                        add("Copy Address", to: menu) { tofu.copy(item.id) }
                    case .resource:
                        let root = view.root
                        add("Copy Address", to: menu) { tofu.copy(item.id) }
                        add("Copy “tofu state show” Command", to: menu) {
                            tofu.copy(tofu.stateShowCommand(item.id, in: root))
                        }
                        add("Open in Terminal", to: menu) { tofu.openInTerminal(item.id, in: root) }
                    case .fact(let fact):
                        add("Copy Value", to: menu, isEnabled: fact.value != nil) { tofu.copy(fact.value ?? "") }
                    }
                case .output(let output):
                    add("Copy Value", to: menu, isEnabled: !output.isSensitive) { tofu.copy(output.value ?? "") }
                    add("Copy Name", to: menu) { tofu.copy(output.name) }
                case .heading, .note, .blank:
                    break
                }
            }
            let actions = view.actions
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for action in MeridianCommands.actions(for: .tofu) {
                guard let action else {
                    menu.addItem(.separator())
                    continue
                }
                add(action.title(actions), to: menu, isEnabled: action.enabled(in: actions)) { action.perform(actions) }
            }
        }

        private func add(_ title: String, to menu: NSMenu, isEnabled: Bool = true,
                         _ perform: @escaping @MainActor () -> Void) {
            let target = MenuTarget(perform)
            menuTargets.append(target)
            let item = NSMenuItem(title: title, action: #selector(MenuTarget.invoke), keyEquivalent: "")
            item.target = target
            item.isEnabled = isEnabled
            menu.addItem(item)
        }
    }
}

private extension StateTreeRow {
    /// The tree row, for a line of the resource tree.
    var treeRow: TofuStateRow? {
        if case .item(let item) = self { item } else { nil }
    }
}

// MARK: - Cell

/// A line of the state table: the Files tree's caret, indentation and
/// guide lines for modules, resources and their attributes; a bullet for
/// an output. Names too long for the pane truncate, with the whole text in
/// the tooltip.
private final class StateTreeCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("stateTreeCell")

    private static let font = PaneStyle.chromeNSFont(size: PaneText.fontSize)
    private static let smallFont = PaneStyle.chromeNSFont(size: 11)
    private static let headingFont = PaneStyle.chromeNSFont(size: PaneText.fontSize, weight: .semibold)
    /// Stands in for a sensitive value, as in the JSON inspector.
    private static let masked = "‹sensitive›"

    private let chevron = NSButton()
    private let label = NSTextField(labelWithString: "")
    /// A module's resource count, at the right edge.
    private let count = NSTextField(labelWithString: "")
    private var chevronLeading: NSLayoutConstraint!
    private var labelAfterChevron: NSLayoutConstraint!
    private var labelAtEdge: NSLayoutConstraint!
    private var depth = 0
    private var onToggle: (() -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        chevron.isBordered = false
        chevron.bezelStyle = .inline
        chevron.imagePosition = .imageOnly
        chevron.contentTintColor = .tertiaryLabelColor
        chevron.target = self
        chevron.action = #selector(toggle)
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.font = PaneStyle.chromeNSFont(size: 10.5)
        count.textColor = .tertiaryLabelColor
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        count.setContentHuggingPriority(.required, for: .horizontal)
        for view in [chevron, label, count] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        textField = label
        chevronLeading = chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FileCellView.inset)
        labelAfterChevron = label.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 3)
        labelAtEdge = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PaneText.inset)
        NSLayoutConstraint.activate([
            chevronLeading,
            labelAfterChevron,
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: FileCellView.chevronWidth),
            chevron.heightAnchor.constraint(equalToConstant: FileCellView.chevronWidth),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -6),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func toggle() { onToggle?() }

    func configure(_ row: StateTreeRow, state: TofuState, date: Date, toggle: @escaping (String) -> Void) {
        var item: TofuStateRow?
        count.stringValue = ""
        toolTip = nil
        switch row {
        case .heading(let title, let detail):
            label.attributedStringValue = Self.text([
                (title, Self.headingFont, PaneStyle.textColor),
                (detail.map { " (\($0))" } ?? "", Self.font, .secondaryLabelColor),
            ])
            toolTip = "Read at \(date.formatted(date: .omitted, time: .shortened))"
                + (state.source == .addresses
                   ? ". tofu show -json couldn’t be read, so the tree comes from tofu state list." : "")
        case .note(let text):
            label.attributedStringValue = Self.text([(text, Self.font, .secondaryLabelColor)])
        case .blank:
            label.stringValue = ""
        case .output(let output):
            label.attributedStringValue = Self.text([
                ("• ", Self.font, .tertiaryLabelColor),
                (output.name + ": ", Self.font, PaneStyle.textColor),
                (output.value ?? Self.masked, Self.font, .secondaryLabelColor),
            ])
            toolTip = output.value.map { "\(output.name): \($0)" } ?? "\(output.name) is sensitive"
        case .item(let treeRow):
            item = treeRow
            configure(treeRow, state: state)
        }
        depth = item?.depth ?? 0
        chevronLeading.constant = FileCellView.inset + CGFloat(depth) * FileCellView.indent
        // Deactivate before activating, so the two never conflict.
        if item == nil {
            labelAfterChevron.isActive = false
            labelAtEdge.isActive = true
        } else {
            labelAtEdge.isActive = false
            labelAfterChevron.isActive = true
        }
        chevron.isHidden = item?.isExpandable != true
        let isExpanded = item?.isExpanded == true
        chevron.image = NSImage(systemSymbolName: isExpanded ? "chevron.down" : "chevron.right",
                                accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        chevron.setAccessibilityLabel(isExpanded ? "Collapse" : "Expand")
        onToggle = item.map { item in { toggle(item.id) } }
        needsDisplay = true
    }

    /// A row of the tree: a module's call, a resource's local address (a
    /// data source's dimmed), or `name: value`.
    private func configure(_ row: TofuStateRow, state: TofuState) {
        switch row.content {
        case .module(let index):
            let module = state.modules[index]
            label.attributedStringValue = Self.text([(module.name, Self.font, PaneStyle.textColor)])
            count.stringValue = module.totalCount.formatted()
            toolTip = module.address
        case .resource(let index):
            let resource = state.resources[index]
            let color = resource.parts.mode == .data ? NSColor.secondaryLabelColor : PaneStyle.textColor
            label.attributedStringValue = Self.text([(resource.parts.local, Self.font, color)], .byTruncatingMiddle)
            toolTip = resource.address
        case .fact(let fact):
            label.attributedStringValue = Self.text([
                (fact.name + ": ", Self.smallFont, .tertiaryLabelColor),
                (fact.value ?? Self.masked, Self.smallFont, .secondaryLabelColor),
            ])
            toolTip = fact.value.map { "\(fact.name): \($0)" } ?? "\(fact.name) is sensitive"
        }
    }

    /// Runs of text on one line; an attributed value's paragraph style
    /// overrides the field's line break mode, so it is set here.
    private static func text(_ runs: [(String, NSFont, NSColor)],
                             _ lineBreak: NSLineBreakMode = .byTruncatingTail) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = lineBreak
        let text = NSMutableAttributedString()
        for (string, font, color) in runs {
            text.append(NSAttributedString(
                string: string.replacingOccurrences(of: "\n", with: " "),
                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]))
        }
        return text
    }

    /// The indent guides, as in the Files tree.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        PaneStyle.dividerColor.setFill()
        for level in 0..<depth {
            let x = FileCellView.inset + CGFloat(level) * FileCellView.indent + FileCellView.chevronWidth / 2
            NSRect(x: x.rounded(.down), y: 0, width: 1, height: bounds.height).fill()
        }
    }
}
