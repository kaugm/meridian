import AppKit
import Quartz
import MeridianCore
import SwiftUI

/// One entry in the tree's context menu, built by `FilesSidebar` and turned
/// into an `NSMenu` by the table.
enum FileMenuItem {
    case action(String, isEnabled: Bool = true, isDestructive: Bool = false, shortcut: Shortcut? = nil,
                perform: @MainActor () -> Void)
    case separator

    /// A key shown beside an item, so the menu teaches the shortcut. Only
    /// shown: the menu bar or the tree's own key handling performs it.
    struct Shortcut {
        let key: String
        let modifiers: NSEvent.ModifierFlags
        init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            self.key = key
            self.modifiers = modifiers
        }
    }
}

/// What the table asks of its owner. Closures rather than a delegate
/// protocol, so the SwiftUI view can supply them inline.
struct FileTreeActions {
    /// Flip a folder's expansion (chevron click).
    var toggle: (String) -> Void
    /// Expand (true) or collapse (false) the selected folder, or move to the
    /// parent (Left on a collapsed row).
    var setExpanded: (String, Bool) -> Void
    /// Double-click, Return, Command-Down.
    var activate: (String) -> Void
    /// The file URL for a path, for Quick Look (Space).
    var fileURL: (String) -> URL
    /// Command-Up.
    var selectParent: () -> Void
    /// Command-Delete: move to the Trash, after confirming.
    var trash: (String) -> Void
    /// The context menu for a path ("" for empty space: the project root).
    var menu: (String) -> [FileMenuItem]
}

/// The file tree's list: an `NSTableView` showing `FilesStore`'s flat rows
/// (ADR 0005).
///
/// SwiftUI's `List` took 240–390 ms to show the first rows after expanding
/// a 10k-entry folder, because it diffs the whole row array. This table is
/// told only what changed: rows differ from the previous update in one
/// contiguous span (an expanded folder's children appear, a collapsed one's
/// disappear), which becomes a single `insertRows`/`removeRows` call.
struct FileTreeTable: NSViewRepresentable {
    let rows: [FileRow]
    @Binding var selection: String?
    let favorites: Set<String>
    /// Changes when the table should become first responder.
    var focusRequest = 0
    let actions: FileTreeActions

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = FileTableView()
        // Plain, not a source list: a source list tints the selected row's
        // text with the system accent; `FileRowView` draws the selection.
        table.style = .plain
        table.headerView = nil
        table.rowSizeStyle = .default
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.focusRingType = .none
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 0)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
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
        table.keyHandler = context.coordinator
        table.previewURL = { [weak coordinator = context.coordinator] in coordinator?.selectedURL }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        context.coordinator.table = table
        context.coordinator.focusRequest = focusRequest
        context.coordinator.update(self)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    // MARK: - Coordinator

    /// Data source, delegate, menu delegate and key handler for the table.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, FileTableKeyHandler {
        weak var table: FileTableView?
        private var rows: [FileRow] = []
        private var favorites: Set<String> = []
        private var actions: FileTreeActions?
        private var selectionBinding: Binding<String?>?
        /// Set while the table's selection is changed from code, so the
        /// delegate doesn't echo it back into the binding.
        private var applyingSelection = false
        /// Keeps menu actions alive while the menu is open.
        private var menuTargets: [MenuTarget] = []
        /// The last focus request handled. Starts at the view's, so a
        /// table made after a request (a mode switch) doesn't act on it.
        var focusRequest = 0

        /// Brings the table up to date with `view`, touching only the rows
        /// that changed.
        func update(_ view: FileTreeTable) {
            actions = view.actions
            selectionBinding = view.$selection
            let favoritesChanged = favorites != view.favorites
            favorites = view.favorites
            guard let table else { return }

            let old = rows
            let new = view.rows
            if old != new {
                rows = new
                // The changed span: everything between the common prefix and suffix.
                var prefix = 0
                let shorter = min(old.count, new.count)
                while prefix < shorter && old[prefix] == new[prefix] { prefix += 1 }
                var suffix = 0
                while suffix < shorter - prefix && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
                let removed = prefix..<(old.count - suffix)
                let inserted = prefix..<(new.count - suffix)
                // Removing rows can move the table's selection; that is not a user choice.
                applyingSelection = true
                table.beginUpdates()
                if !removed.isEmpty { table.removeRows(at: IndexSet(integersIn: removed), withAnimation: []) }
                if !inserted.isEmpty { table.insertRows(at: IndexSet(integersIn: inserted), withAnimation: []) }
                table.endUpdates()
                applyingSelection = false
            } else if favoritesChanged {
                table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count), columnIndexes: [0])
            }
            syncSelection(view.selection)
            if focusRequest != view.focusRequest {
                focusRequest = view.focusRequest
                if table.selectedRow < 0 && !rows.isEmpty {
                    table.selectRowIndexes([0], byExtendingSelection: false)
                }
                table.window?.makeFirstResponder(table)
            }
        }

        /// Selects the row for `path` (or none), scrolling it into view when
        /// the selection came from code (reveal, filter, Command-Up).
        private func syncSelection(_ path: String?) {
            guard let table else { return }
            let index = path.flatMap { target in rows.firstIndex { $0.path == target } }
            let current = table.selectedRow >= 0 ? table.selectedRow : nil
            guard index != current else { return }
            applyingSelection = true
            if let index {
                table.selectRowIndexes([index], byExtendingSelection: false)
                table.scrollRowToVisible(index)
            } else {
                table.deselectAll(nil)
            }
            applyingSelection = false
        }

        // MARK: Data source and delegate

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("FileCell")
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? FileCellView ?? {
                let cell = FileCellView()
                cell.identifier = identifier
                return cell
            }()
            let item = rows[row]
            cell.configure(item, isFavorite: favorites.contains(item.path)) { [weak self] in
                self?.actions?.toggle(item.path)
            }
            FileTreeBenchmark.rowAppeared?(item.path)
            return cell
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { 24 }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let identifier = NSUserInterfaceItemIdentifier("FileRow")
            return tableView.makeView(withIdentifier: identifier, owner: nil) as? FileRowView ?? {
                let view = FileRowView()
                view.identifier = identifier
                return view
            }()
        }

        /// The selected row's file, for Quick Look.
        var selectedURL: URL? {
            guard let table, table.selectedRow >= 0, table.selectedRow < rows.count else { return nil }
            return actions?.fileURL(rows[table.selectedRow].path)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
                QLPreviewPanel.shared().reloadData()
            }
            guard !applyingSelection, let table else { return }
            let path = table.selectedRow >= 0 && table.selectedRow < rows.count ? rows[table.selectedRow].path : nil
            if selectionBinding?.wrappedValue != path { selectionBinding?.wrappedValue = path }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            guard sender.clickedRow >= 0, sender.clickedRow < rows.count else { return }
            actions?.activate(rows[sender.clickedRow].path)
        }

        // MARK: Keys

        func handleKey(_ event: NSEvent, in table: FileTableView) -> Bool {
            guard let actions else { return false }
            let selected = table.selectedRow >= 0 && table.selectedRow < rows.count ? rows[table.selectedRow] : nil
            let command = event.modifierFlags.contains(.command)
            switch event.keyCode {
            case 36, 76: // Return, Enter
                guard let selected else { return false }
                actions.activate(selected.path)
            case 49: // Space
                guard selected != nil else { return false }
                table.toggleQuickLook()
            case 125 where command: // Command-Down
                guard let selected else { return false }
                actions.activate(selected.path)
            case 126 where command: // Command-Up
                actions.selectParent()
            case 51 where command: // Command-Delete, as in Finder
                guard let selected else { return false }
                actions.trash(selected.path)
            case 124: // Right
                guard let selected else { return false }
                actions.setExpanded(selected.path, true)
            case 123: // Left
                guard let selected else { return false }
                actions.setExpanded(selected.path, false)
            default:
                return false
            }
            return true
        }

        // MARK: Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menuTargets.removeAll()
            guard let table, let actions else { return }
            let row = table.clickedRow
            let path = row >= 0 && row < rows.count ? rows[row].path : ""
            for item in actions.menu(path) {
                switch item {
                case .separator:
                    if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
                case .action(let title, let isEnabled, let isDestructive, let shortcut, let perform):
                    let target = MenuTarget(perform)
                    menuTargets.append(target)
                    let menuItem = NSMenuItem(title: title, action: #selector(MenuTarget.invoke),
                                              keyEquivalent: shortcut?.key ?? "")
                    if let shortcut { menuItem.keyEquivalentModifierMask = shortcut.modifiers }
                    menuItem.target = target
                    menuItem.isEnabled = isEnabled
                    if isDestructive {
                        menuItem.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.systemRed])
                    }
                    menu.addItem(menuItem)
                }
            }
            if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
            menu.autoenablesItems = false
        }
    }
}

/// Wraps a closure as an Objective-C menu action. Also used by the
/// terminal's tab menu (`TerminalSwitcher`).
@MainActor
final class MenuTarget: NSObject {
    private let perform: @MainActor () -> Void
    init(_ perform: @escaping @MainActor () -> Void) { self.perform = perform }
    @objc func invoke() { perform() }
}

// MARK: - Table and cells

/// Receives the keys the tree handles itself.
@MainActor
protocol FileTableKeyHandler: AnyObject {
    /// Returns true when the key was handled.
    func handleKey(_ event: NSEvent, in table: FileTableView) -> Bool
}

/// `NSTableView` with the tree's keyboard: Return and Command-Down open,
/// Command-Up goes to the parent, Left/Right collapse and expand,
/// Command-Delete moves to the Trash (here, not in the menu bar, where it
/// would take the key from the editor's delete-to-line-start), Space
/// toggles Quick Look (`QLPreviewPanel`; SwiftUI's `quickLookPreview` is a
/// cross-import overlay that `test.sh` builds without). Everything else
/// (arrows, type-to-select) is the table's own.
final class FileTableView: NSTableView, @MainActor QLPreviewPanelDataSource {
    weak var keyHandler: (any FileTableKeyHandler)?
    /// The file Quick Look shows: the selected row's.
    var previewURL: (() -> URL?)?

    // MARK: Quick Look

    /// Space: shows or hides the Quick Look panel, as in Finder.
    func toggleQuickLook() {
        let panel = QLPreviewPanel.shared()!
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    // AppKit calls these on the main thread; the SDK just doesn't say so.
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = self }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL?() == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURL?() as NSURL?
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        if keyHandler?.handleKey(event, in: self) == true { return }
        super.keyDown(with: event)
    }

    /// A right-click selects the row under it first, like Finder, so the
    /// menu and the selection agree.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 && !selectedRowIndexes.contains(row) {
            selectRowIndexes([row], byExtendingSelection: false)
        }
        return super.menu(for: event)
    }
}

/// One tree row: disclosure chevron, file type icon, name (with filter
/// matches highlighted) and small badges. Depth shows by indentation
/// alone; there are no indent guide lines.
final class FileCellView: NSTableCellView {
    private let chevron = NSButton()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badges = NSStackView()
    private let spinner = NSProgressIndicator()
    private var leading: NSLayoutConstraint!
    private var onToggle: (() -> Void)?
    private var row: FileRow?

    /// Indentation per level, in points.
    static let indent: CGFloat = 12
    /// The chevron's distance from the cell's leading edge at depth 0.
    static let inset: CGFloat = 10
    static let chevronWidth: CGFloat = 14

    override init(frame: NSRect) {
        super.init(frame: frame)
        chevron.isBordered = false
        chevron.bezelStyle = .inline
        chevron.imagePosition = .imageOnly
        chevron.contentTintColor = .secondaryLabelColor
        chevron.target = self
        chevron.action = #selector(toggle)
        chevron.setAccessibilityLabel("Expand")

        icon.imageScaling = .scaleProportionallyUpOrDown
        // One line; `title(_:)` sets the truncation, since an attributed
        // value's paragraph style overrides the field's line break mode.
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingMiddle
        textField = label
        imageView = icon

        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        badges.orientation = .horizontal
        badges.spacing = 4

        for view in [chevron, icon, label, badges] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        leading = chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            leading,
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: Self.chevronWidth),
            chevron.heightAnchor.constraint(equalToConstant: Self.chevronWidth),
            icon.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 3),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: FileIcon.size),
            icon.heightAnchor.constraint(equalToConstant: FileIcon.size),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            badges.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
            badges.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            badges.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ row: FileRow, isFavorite: Bool, toggle: @escaping () -> Void) {
        onToggle = toggle
        self.row = row
        leading.constant = Self.inset + CGFloat(row.depth) * Self.indent
        chevron.isHidden = !row.isDirectory
        chevron.image = NSImage(systemSymbolName: row.isExpanded ? "chevron.down" : "chevron.right",
                                accessibilityDescription: row.isExpanded ? "Collapse" : "Expand")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))

        icon.image = FileIcon.image(for: row.name, isDirectory: row.isDirectory, isExpanded: row.isExpanded)
        applyColors()
        alphaValue = row.isIgnored ? 0.5 : 1
        toolTip = row.path

        badges.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if row.isSymlink { badges.addArrangedSubview(Self.badge("arrow.turn.up.right", .tertiaryLabelColor)) }
        if isFavorite { badges.addArrangedSubview(Self.badge("star.fill", .systemYellow)) }
        if row.isLoading {
            badges.addArrangedSubview(spinner)
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }

    @objc private func toggle() { onToggle?() }

    /// The table sets `.emphasized` on a selected row in a focused table;
    /// the attributed name doesn't follow it by itself, and accent-coloured
    /// matches would vanish into the accent-coloured highlight.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { if backgroundStyle != oldValue { applyColors() } }
    }

    private func applyColors() {
        guard let row else { return }
        let emphasized = backgroundStyle == .emphasized
        // Bundled icons keep their own colours; the SF Symbol fallback is a template.
        icon.contentTintColor = icon.image?.isTemplate == true ? .secondaryLabelColor : nil
        chevron.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        label.attributedStringValue = Self.title(row, emphasized: emphasized)
    }

    private static func badge(_ symbol: String, _ color: NSColor) -> NSImageView {
        let view = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        view.symbolConfiguration = .init(pointSize: 9, weight: .regular)
        view.contentTintColor = color
        return view
    }

    /// One line, truncated in the middle. Without it the attributed string's
    /// default paragraph style wraps a long name onto a second line, which
    /// spilled over the next row.
    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        return style
    }()

    /// The name, with the filter's matched characters bold (and tinted,
    /// unless the row is highlighted).
    private static func title(_ row: FileRow, emphasized: Bool) -> NSAttributedString {
        let font = PaneStyle.chromeNSFont(size: 12)
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        let text = NSMutableAttributedString(string: row.name, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
        ])
        guard !row.matches.isEmpty else { return text }
        let matched = Set(row.matches)
        var offset = 0
        for index in row.name.indices {
            if matched.contains(offset) {
                let range = NSRange(index..<row.name.index(after: index), in: row.name)
                text.addAttributes([.font: PaneStyle.chromeNSFont(size: 12, weight: .bold),
                                    .foregroundColor: emphasized ? color : PaneStyle.accentColor], range: range)
            }
            offset += 1
        }
        return text
    }
}

/// A tree row's background: the selection is a rounded wash of the accent
/// (`PaneStyle`) rather than the system's solid highlight, and the row's
/// contents keep their normal colours on it.
final class FileRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        PaneStyle.accentWashColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    /// Normal, not emphasized: the wash is light, so text stays dark on it.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    /// Never emphasized, so a source list doesn't tint the selected row's
    /// text with the system accent.
    override var isEmphasized: Bool {
        get { false }
        set {}
    }
}
