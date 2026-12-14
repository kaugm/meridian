import AppKit
import MeridianTofu
import SwiftUI

/// A row of the state tree: a module or a resource. Children are made when
/// a module is first expanded, so a 5k-resource state costs only the rows
/// shown (ADR 0005: long lists are AppKit).
@MainActor
private final class StateItem: NSObject {
    enum Kind {
        case module(Int)
        /// A resource; `ranges` highlight a filter's matches in `title`.
        case resource(Int, ranges: [Range<Int>])
    }

    let kind: Kind
    let title: String
    /// The row's height at the width it was last measured for.
    var measured: (width: CGFloat, height: CGFloat)?
    private var made: [StateItem]?
    private unowned let state: TofuState

    init(_ kind: Kind, title: String, state: TofuState) {
        self.kind = kind
        self.title = title
        self.state = state
    }

    var children: [StateItem] {
        if let made { return made }
        guard case .module(let index) = kind else { return [] }
        let children = Self.items(of: state.modules[index], in: state)
        made = children
        return children
    }

    var isModule: Bool {
        if case .module = kind { true } else { false }
    }

    var resource: TofuStateResource? {
        if case .resource(let index, _) = kind { state.resources[index] } else { nil }
    }

    /// Module address, or resource address.
    var address: String {
        switch kind {
        case .module(let index): state.modules[index].address
        case .resource(let index, _): state.resources[index].address
        }
    }

    /// A module's calls first, then its resources by their local address.
    static func items(of module: TofuStateModule, in state: TofuState) -> [StateItem] {
        module.children.map { StateItem(.module($0), title: state.modules[$0].name, state: state) }
            + module.resources.map { StateItem(.resource($0, ranges: []), title: state.resources[$0].parts.local, state: state) }
    }
}

/// The state tree: modules › resources, with counts per module and type
/// icons; while the filter has text, the matching resources by full
/// address with the matches highlighted. Selecting a resource shows it in
/// the editor area; its context menu copies the address or the `tofu state
/// show` command, opens that command in a terminal, or shows the source,
/// then lists the pane's OpenTofu actions: the outline's own menu hides the
/// pane's, so Plan… and Validate must be reachable from a row too.
struct StateOutline: NSViewRepresentable {
    let tofu: TofuStore
    let root: TofuRoot
    let state: TofuState
    let matches: [TofuStateMatch]?
    /// For the pane's actions in the menu.
    let actions: ActionContext
    /// Changes when the rows do.
    let revision: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = NSOutlineView()
        outline.headerView = nil
        outline.style = .plain
        outline.backgroundColor = PaneStyle.backgroundColor
        outline.rowSizeStyle = .custom
        outline.rowHeight = StateCell.minimumHeight
        outline.intercellSpacing = NSSize(width: 0, height: 0)
        outline.indentationPerLevel = 12
        outline.allowsMultipleSelection = false
        outline.focusRingType = .none
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.doubleAction = #selector(Coordinator.doubleClicked(_:))
        outline.menu = context.coordinator.makeMenu()
        context.coordinator.outline = outline

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = PaneStyle.backgroundColor
        // Names wrap at the pane's width: re-measure when it changes.
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.widthMayHaveChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.tofu = tofu
        coordinator.actions = actions
        if coordinator.root?.path != root.path { coordinator.forgetExpansion() }
        coordinator.root = root
        if coordinator.revision != revision || coordinator.state !== state {
            coordinator.revision = revision
            coordinator.reload(state, matches: matches)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuItemValidation, NSMenuDelegate {
        weak var outline: NSOutlineView?
        var actions: ActionContext?
        /// The pane's actions in the menu, by item tag.
        private var paneActions: [MeridianAction] = []
        weak var tofu: TofuStore?
        var root: TofuRoot?
        var revision = -1
        fileprivate var state: TofuState?
        private var roots: [StateItem] = []
        /// Expanded modules by address, kept across reloads.
        private var expanded: Set<String> = []
        private var isReloading = false

        /// Another root: its modules aren't the ones expanded before.
        func forgetExpansion() {
            expanded = []
        }

        func reload(_ state: TofuState, matches: [TofuStateMatch]?) {
            self.state = state
            if let matches {
                roots = matches.map {
                    StateItem(.resource($0.resource, ranges: $0.ranges), title: state.resources[$0.resource].address, state: state)
                }
            } else {
                roots = StateItem.items(of: state.root, in: state)
            }
            isReloading = true
            if measuredWidth == 0 { widthMayHaveChanged(nil) }
            outline?.reloadData()
            if matches == nil { restoreExpansion(roots) }
            isReloading = false
            selectDetail()
        }

        private func restoreExpansion(_ items: [StateItem]) {
            for item in items where item.isModule && expanded.contains(item.address) {
                outline?.expandItem(item)
                restoreExpansion(item.children)
            }
        }

        /// Selects the row of the resource shown in the editor area, if listed.
        private func selectDetail() {
            guard let outline, let address = tofu?.detail?.resource.address else { return }
            for row in 0..<outline.numberOfRows {
                if (outline.item(atRow: row) as? StateItem)?.resource?.address == address {
                    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    return
                }
            }
        }

        // MARK: Data source

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            guard let item = item as? StateItem else { return roots.count }
            return item.children.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let item = item as? StateItem else { return roots[index] }
            return item.children[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? StateItem)?.isModule == true
        }

        func outlineViewItemDidExpand(_ notification: Notification) {
            guard !isReloading, let item = notification.userInfo?["NSObject"] as? StateItem else { return }
            expanded.insert(item.address)
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard !isReloading, let item = notification.userInfo?["NSObject"] as? StateItem else { return }
            expanded.remove(item.address)
        }

        // MARK: Rows

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let item = item as? StateItem, let content = content(of: item) else { return nil }
            let cell = (outlineView.makeView(withIdentifier: StateCell.identifier, owner: nil) as? StateCell) ?? StateCell()
            cell.configure(symbol: content.symbol, title: content.title, count: content.count, tooltip: item.address)
            return cell
        }

        /// One line, or as many as the name wraps to at the pane's width.
        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            // Until the pane has its width, every row is one line: measuring
            // at a placeholder width would wrap names that fit.
            guard let item = item as? StateItem, measuredWidth > 0 else { return StateCell.minimumHeight }
            if let measured = item.measured, measured.width == measuredWidth { return measured.height }
            guard let content = content(of: item) else { return StateCell.minimumHeight }
            let indent = cellOrigin + CGFloat(outlineView.level(forItem: item)) * outlineView.indentationPerLevel
            let height = StateCell.height(for: content.title, count: content.count, cellWidth: measuredWidth - indent)
            item.measured = (measuredWidth, height)
            return height
        }

        /// The width rows were measured at; 0 until the pane is laid out.
        private var measuredWidth: CGFloat = 0
        /// Where a top-level cell starts, after the disclosure triangle.
        private var cellOrigin: CGFloat = 16

        /// The pane was laid out or resized: re-measure the rows if the
        /// width they wrap at changed.
        @objc func widthMayHaveChanged(_ notification: Notification?) {
            guard let outline else { return }
            let width = outline.enclosingScrollView?.contentSize.width ?? 0
            if outline.numberOfRows > 0 {
                let row = outline.frameOfCell(atColumn: 0, row: 0)
                cellOrigin = row.minX - CGFloat(outline.level(forRow: 0)) * outline.indentationPerLevel
            }
            guard width > 50, width != measuredWidth else { return }
            measuredWidth = width
            guard outline.numberOfRows > 0 else { return }
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            outline.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<outline.numberOfRows))
            NSAnimationContext.endGrouping()
        }

        /// A row's icon, highlighted name and count.
        private func content(of item: StateItem) -> (symbol: String, title: NSAttributedString, count: String)? {
            guard let state else { return nil }
            switch item.kind {
            case .module(let index):
                return ("shippingbox", NSAttributedString(string: item.title, attributes: Self.text),
                        state.modules[index].totalCount.formatted())
            case .resource(let index, let ranges):
                let resource = state.resources[index]
                let isData = resource.parts.mode == .data
                return (isData ? "magnifyingglass" : TofuResourceSymbol.symbol(for: resource.parts.type),
                        Self.title(item.title, ranges: ranges, isData: isData), "")
            }
        }

        private static let font = StateCell.font
        private static let text: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: PaneStyle.textColor, .paragraphStyle: wrapping,
        ]
        /// Measured and drawn the same way: word wrap, long words broken.
        private static let wrapping: NSParagraphStyle = {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            return style
        }()

        /// The address, data sources dimmed, matches on the accent wash.
        private static func title(_ text: String, ranges: [Range<Int>], isData: Bool) -> NSAttributedString {
            let title = NSMutableAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: isData ? NSColor.secondaryLabelColor : PaneStyle.textColor,
                .paragraphStyle: wrapping,
            ])
            let length = (text as NSString).length
            for range in ranges where range.upperBound <= length {
                title.addAttribute(.backgroundColor, value: PaneStyle.accentColor.withAlphaComponent(0.3),
                                   range: NSRange(location: range.lowerBound, length: range.count))
            }
            return title
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isReloading, let outline, let tofu, let root else { return }
            let row = outline.selectedRow
            guard row >= 0, let resource = (outline.item(atRow: row) as? StateItem)?.resource else { return }
            if tofu.detail?.resource.address != resource.address || tofu.detail?.root.path != root.path {
                tofu.showResource(resource, in: root)
            }
        }

        // MARK: Actions

        @objc func doubleClicked(_ sender: Any?) {
            guard let outline, let item = clickedItem else { return }
            if item.isModule {
                if outline.isItemExpanded(item) { outline.collapseItem(item) } else { outline.expandItem(item) }
            } else if let resource = item.resource, let root {
                tofu?.showResource(resource, in: root)
            }
        }

        func makeMenu() -> NSMenu {
            let menu = NSMenu()
            menu.delegate = self
            return menu
        }

        /// Rebuilt on each opening, since the pane's titles change
        /// ("Validate <root>").
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            for (title, action) in [("Copy Address", #selector(copyAddress(_:))),
                                    ("Copy “tofu state show” Command", #selector(copyCommand(_:))),
                                    ("Open in Terminal", #selector(openInTerminal(_:)))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            guard let actions else { return }
            paneActions = []
            menu.addItem(.separator())
            for action in MeridianCommands.actions(for: .tofu) {
                guard let action else { menu.addItem(.separator()); continue }
                let item = NSMenuItem(title: action.title(actions), action: #selector(runPaneAction(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.tag = paneActions.count
                paneActions.append(action)
                menu.addItem(item)
            }
        }

        @objc func runPaneAction(_ sender: NSMenuItem) {
            guard let actions, paneActions.indices.contains(sender.tag) else { return }
            paneActions[sender.tag].perform(actions)
        }

        private var clickedItem: StateItem? {
            guard let outline else { return nil }
            let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
            return row >= 0 ? outline.item(atRow: row) as? StateItem : nil
        }

        @objc func copyAddress(_ sender: Any?) {
            guard let item = clickedItem else { return }
            tofu?.copy(item.address)
        }

        @objc func copyCommand(_ sender: Any?) {
            guard let address = clickedItem?.resource?.address, let root, let tofu else { return }
            tofu.copy(tofu.stateShowCommand(address, in: root))
        }

        @objc func openInTerminal(_ sender: Any?) {
            guard let address = clickedItem?.resource?.address, let root else { return }
            tofu?.openInTerminal(address, in: root)
        }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            if item.action == #selector(runPaneAction(_:)) {
                guard let actions, paneActions.indices.contains(item.tag) else { return false }
                return paneActions[item.tag].isEnabled(actions)
            }
            guard let row = clickedItem else { return false }
            if item.action == #selector(copyAddress(_:)) { return !row.address.isEmpty }
            return row.resource != nil
        }
    }
}

/// A row: the type's icon, the name (highlighted), and a module's count.
/// A name too long for the pane wraps onto more lines, and the row grows
/// to fit them (`height(for:)`), with the icon and count on its first line.
private final class StateCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("stateCell")

    // MARK: Metrics

    /// A one-line row, as tall as a row of the file tree.
    static let minimumHeight: CGFloat = 24
    static let font = PaneStyle.chromeNSFont(size: 11.5)
    /// Lays names out exactly as a row's label does, to measure them.
    private static let measuringLabel = makeLabel()
    /// A cell laid out at a row's width, to learn its label's width.
    private static let prototype = StateCell()
    /// One line of the name, as a label lays it out.
    static let lineHeight: CGFloat = {
        measuringLabel.attributedStringValue = NSAttributedString(string: "M", attributes: [.font: font])
        return ceil(measuringLabel.intrinsicContentSize.height)
    }()
    /// Above and below the name: what centres one line in a one-line row.
    static let verticalPadding = floor((minimumHeight - lineHeight) / 2)
    private static let iconLeading: CGFloat = 2
    private static let iconWidth: CGFloat = 14
    private static let labelLeading: CGFloat = 5
    private static let countGap: CGFloat = 6
    private static let trailing: CGFloat = 8
    static let countFont = PaneStyle.chromeNSFont(size: 10.5)

    /// The row's height for `title` in a cell `cellWidth` wide: one line
    /// is the minimum height, and each wrapped line adds its own height.
    /// The label's width comes from laying out a real cell and its lines
    /// from a label set up like the real one, so measured and drawn
    /// rows always agree.
    static func height(for title: NSAttributedString, count: String, cellWidth: CGFloat) -> CGFloat {
        // Most names fit: no layout needed to know that.
        let roughLabelWidth = cellWidth - iconLeading - iconWidth - labelLeading - countGap - trailing
            - (count.isEmpty ? 0 : ceil((count as NSString).size(withAttributes: [.font: countFont]).width))
        if ceil(title.size().width) + 8 <= roughLabelWidth { return minimumHeight }
        prototype.frame = NSRect(x: 0, y: 0, width: cellWidth, height: minimumHeight)
        prototype.label.attributedStringValue = title
        prototype.count.stringValue = count
        prototype.layoutSubtreeIfNeeded()
        let labelWidth = prototype.label.frame.width
        guard labelWidth > 20 else { return minimumHeight }
        measuringLabel.attributedStringValue = title
        measuringLabel.preferredMaxLayoutWidth = labelWidth
        let height = ceil(measuringLabel.intrinsicContentSize.height)
        return max(minimumHeight, height + 2 * verticalPadding)
    }

    /// A row's name: wraps by word, breaking a word too long for a line.
    private static func makeLabel() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = false
        label.isSelectable = false
        return label
    }

    private let icon = NSImageView()
    private let label = StateCell.makeLabel()
    private let count = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.contentTintColor = .secondaryLabelColor
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .regular)
        // The row's height comes from `height(for:)`; the label fills it
        // rather than keeping its one-line natural height.
        label.setContentHuggingPriority(.defaultLow, for: .vertical)
        label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        count.font = Self.countFont
        count.textColor = .tertiaryLabelColor
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        count.setContentHuggingPriority(.required, for: .horizontal)
        for view in [icon, label, count] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        textField = label
        // The icon and count sit on the name's first line, so a wrapped
        // row reads top-down like the one-line rows around it.
        let firstLine = Self.minimumHeight / 2
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconLeading),
            icon.centerYAnchor.constraint(equalTo: topAnchor, constant: firstLine),
            icon.widthAnchor.constraint(equalToConstant: Self.iconWidth),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Self.labelLeading),
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.verticalPadding),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.verticalPadding),
            count.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: Self.countGap),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailing),
            count.centerYAnchor.constraint(equalTo: topAnchor, constant: firstLine),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(symbol: String, title: NSAttributedString, count: String, tooltip: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        label.attributedStringValue = title
        self.count.stringValue = count
        toolTip = tooltip
    }
}
