import AppKit
import Quartz
import MeridianCore
import MeridianGit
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
    /// `:` or `/`, as in Vim: opens the Power Menu on that mode.
    var openPowerMenu: (PaletteMode) -> Void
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
///
/// Expanded folders stick to the top while their contents scroll past
/// (`StickyFolderHeader`), so a deep scroll still shows where you are.
struct FileTreeTable: NSViewRepresentable {
    let rows: [FileRow]
    @Binding var selection: String?
    let favorites: Set<String>
    /// Git status per path, with folders rolled up (`GitBadges`).
    var gitBadges = GitBadges.empty
    /// Set when the table should take the keyboard; it clears it.
    @Binding var wantsFocus: Bool
    /// Space right of the git dots, from the tree's right edge, that makes
    /// them end where the window's inset lines do (ADR 0042).
    let trailingInset: CGFloat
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

        // The pinned folders float over the rows, under the scroller.
        let header = context.coordinator.header
        header.isHidden = true
        scroll.addSubview(header, positioned: .above, relativeTo: scroll.contentView)
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.observe(scroll)

        context.coordinator.table = table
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
        weak var scroll: NSScrollView?
        /// The expanded folders pinned to the top (`StickyFolders`).
        let header = StickyFolderHeader()
        private var sticky = StickyFolders.Layout.none
        /// What the header rows were last filled with, so scrolling
        /// within the same folders doesn't rebuild them.
        private var stickyContents: (indices: [Int], rows: [FileRow], selected: Int, favorites: Set<String>)?
        /// A folder collapsed from its header, and its slot: once its
        /// rows are gone, it is scrolled to where its header was, as its
        /// contents may have been all that was in view.
        private var revealAfterCollapse: (path: String, slot: Int)?
        private var rows: [FileRow] = []
        private var favorites: Set<String> = []
        private var gitBadges = GitBadges.empty
        /// `FileTreeTable.trailingInset` as last passed in.
        private var trailingInset: CGFloat = 0
        private var actions: FileTreeActions?
        private var selectionBinding: Binding<String?>?
        /// Set while the table's selection is changed from code, so the
        /// delegate doesn't echo it back into the binding.
        private var applyingSelection = false
        /// Keeps menu actions alive while the menu is open.
        private var menuTargets: [MenuTarget] = []

        /// Brings the table up to date with `view`, touching only the rows
        /// that changed.
        func update(_ view: FileTreeTable) {
            actions = view.actions
            selectionBinding = view.$selection
            let favoritesChanged = favorites != view.favorites || gitBadges != view.gitBadges
            favorites = view.favorites
            if gitBadges != view.gitBadges {
                gitBadges = view.gitBadges
                stickyContents = nil
            }
            guard let table else { return }
            trailingInset = view.trailingInset
            updateTrailingInsets()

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
                if let pending = revealAfterCollapse {
                    revealAfterCollapse = nil
                    if let index = rows.firstIndex(where: { $0.path == pending.path }) {
                        scroll(toRow: index, slot: pending.slot)
                    }
                }
                updateSticky()
                // Rows moved under the pointer.
                table.updateHover()
            } else if favoritesChanged {
                table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count), columnIndexes: [0])
            }
            syncSelection(view.selection)
            updateSticky()
            if view.wantsFocus {
                // Later, as a table just made isn't in its window yet.
                let wantsFocus = view.$wantsFocus
                DispatchQueue.main.async { [weak self, weak table] in
                    guard wantsFocus.wrappedValue, let self, let table, let window = table.window else { return }
                    wantsFocus.wrappedValue = false
                    if table.selectedRow < 0 && !self.rows.isEmpty {
                        table.selectRowIndexes([0], byExtendingSelection: false)
                    }
                    window.makeFirstResponder(table)
                }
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
                keepSelectionClear()
            } else {
                table.deselectAll(nil)
            }
            applyingSelection = false
        }

        // MARK: Sticky folders

        /// Every row is this tall; `StickyFolders` relies on it.
        static let rowHeight: CGFloat = 24

        /// Updates the pinned folders as the tree scrolls or resizes.
        func observe(_ scroll: NSScrollView) {
            self.scroll = scroll
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(clipViewChanged),
                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            center.addObserver(self, selector: #selector(clipViewChanged),
                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        }

        @objc private func clipViewChanged(_ notification: Notification) {
            updateTrailingInsets()
            updateSticky()
        }

        /// The inset for the rows' right-hand columns: the one asked for,
        /// less what a scroller that is always shown already takes.
        private var cellTrailingInset: CGFloat {
            guard let scroll else { return trailingInset }
            return max(0, trailingInset - (scroll.bounds.width - scroll.contentView.frame.maxX))
        }

        /// Moves the rows in view to the current inset, as it changes with
        /// the window's width; rows made later get it as they are made.
        private func updateTrailingInsets() {
            let inset = cellTrailingInset
            table?.enumerateAvailableRowViews { rowView, _ in
                for case let cell as FileCellView in rowView.subviews { cell.trailingInset = inset }
            }
        }

        /// Works out which folders stick at the current scroll position and
        /// shows them over the top of the rows.
        func updateSticky() {
            guard let table, let scroll else { return }
            let clip = scroll.contentView
            let inset = scroll.contentInsets.top
            let height = clip.bounds.height - inset
            // At most seven, and never more than 40% of the pane.
            let maxCount = min(7, Int(height * 0.4 / Self.rowHeight))
            sticky = StickyFolders.layout(rows: rows, top: Double(clip.bounds.minY + inset),
                                          rowHeight: Double(Self.rowHeight), maxCount: maxCount)
            let headerHeight = CGFloat(sticky.height(rowHeight: Double(Self.rowHeight)))
            table.stickyInset = headerHeight
            guard !sticky.rows.isEmpty else {
                header.isHidden = true
                stickyContents = nil
                return
            }
            let content = clip.frame
            header.frame = NSRect(x: content.minX,
                                  y: scroll.isFlipped ? content.minY + inset : content.maxY - inset - headerHeight,
                                  width: content.width, height: headerHeight)
            header.isHidden = false
            let views = header.layOut(count: sticky.rows.count, rowHeight: Self.rowHeight,
                                      offset: CGFloat(sticky.offset))
            let trailing = cellTrailingInset
            for view in views { view.cell.trailingInset = trailing }

            let pinned = sticky.rows.map { rows[$0] }
            let selected = table.selectedRow
            if let last = stickyContents, last.indices == sticky.rows, last.rows == pinned,
               last.selected == selected, last.favorites == favorites { return }
            stickyContents = (sticky.rows, pinned, selected, favorites)
            for (slot, (index, view)) in zip(sticky.rows, views).enumerated() {
                let item = rows[index]
                view.cell.configure(item, isFavorite: favorites.contains(item.path),
                                    git: gitBadges.status(for: item.path)) { [weak self] in
                    self?.revealAfterCollapse = (item.path, slot)
                    self?.actions?.toggle(item.path)
                }
                view.isSelected = index == selected
                view.onClick = { [weak self] in self?.revealFromHeader(index, slot: slot) }
                view.onMenu = { [weak self] in self?.headerMenu(for: index) }
            }
        }

        /// A click on a header: scrolls the folder's row to where its header
        /// was and selects it.
        private func revealFromHeader(_ index: Int, slot: Int) {
            guard let table, index < rows.count else { return }
            scroll(toRow: index, slot: slot)
            table.selectRowIndexes([index], byExtendingSelection: false)
            table.window?.makeFirstResponder(table)
        }

        /// Scrolls so the row sits at the given header slot, its parents
        /// pinned above it.
        private func scroll(toRow index: Int, slot: Int) {
            guard let table, let scroll else { return }
            let y = table.rect(ofRow: index).minY - CGFloat(slot) * Self.rowHeight
            scrollTo(y: y, table: table, scroll: scroll)
        }

        private func scrollTo(y: CGFloat, table: NSTableView, scroll: NSScrollView) {
            let clip = scroll.contentView
            let inset = scroll.contentInsets.top
            let maxY = max(-inset, table.frame.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(y - inset, -inset), maxY)))
            scroll.reflectScrolledClipView(clip)
        }

        /// The table scrolls a row it selects just into view, which can
        /// leave it under the headers (Up arrow, a reveal): this scrolls it
        /// out from under them. A selected folder shown as a header counts
        /// as visible.
        private func keepSelectionClear() {
            guard let table, let scroll else { return }
            let selected = table.selectedRow
            guard selected >= 0 else { return }
            // Scrolling changes the headers, so settle over a few passes.
            for _ in 0..<4 {
                updateSticky()
                guard !sticky.rows.contains(selected) else { return }
                let rect = table.rect(ofRow: selected)
                let top = scroll.contentView.bounds.minY + scroll.contentInsets.top
                let covered = top + table.stickyInset - rect.minY
                guard covered > 0, rect.maxY > top else { return }
                scrollTo(y: top - covered, table: table, scroll: scroll)
            }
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
            cell.trailingInset = cellTrailingInset
            cell.configure(item, isFavorite: favorites.contains(item.path),
                           git: gitBadges.status(for: item.path)) { [weak self] in
                self?.actions?.toggle(item.path)
            }
            FileTreeBenchmark.rowAppeared?(item.path)
            if !item.path.isEmpty { LaunchTiming.mark("first file row") }
            return cell
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { Self.rowHeight }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let identifier = NSUserInterfaceItemIdentifier("FileRow")
            return tableView.makeView(withIdentifier: identifier, owner: nil) as? FileRowView ?? {
                let view = FileRowView()
                view.identifier = identifier
                return view
            }()
        }

        /// A reused row view starts out showing the hover only if it is
        /// for the row under the pointer.
        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            (rowView as? FileRowView)?.isHovered = row == (tableView as? FileTableView)?.hoveredRow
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
            guard let table else { return }
            keepSelectionClear()
            updateSticky()
            guard !applyingSelection else { return }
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
            if let mode = PowerMenu.mode(for: event) {
                actions.openPowerMenu(mode)
                return true
            }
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
            fill(menu, for: row >= 0 && row < rows.count ? rows[row].path : "", actions: actions)
        }

        /// A header's context menu: the folder's own, after selecting it,
        /// as a right-click on its row would.
        private func headerMenu(for index: Int) -> NSMenu? {
            guard let table, let actions, index < rows.count else { return nil }
            table.selectRowIndexes([index], byExtendingSelection: false)
            menuTargets.removeAll()
            let menu = NSMenu()
            fill(menu, for: rows[index].path, actions: actions)
            return menu
        }

        /// Adds the owner's items for `path` to `menu`.
        private func fill(_ menu: NSMenu, for path: String, actions: FileTreeActions) {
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

    /// A menu item that runs `perform`. The item keeps its target alive
    /// (a menu item holds its target weakly) through `representedObject`.
    static func item(_ title: String, perform: @escaping @MainActor () -> Void) -> NSMenuItem {
        let target = MenuTarget(perform)
        let item = NSMenuItem(title: title, action: #selector(invoke), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        return item
    }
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
    /// The height of the pinned folders over the top of the visible rows;
    /// the rows under them aren't hovered.
    var stickyInset: CGFloat = 0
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

    // MARK: Hover

    /// The row under the pointer, which `FileRowView` highlights across the
    /// pane's whole width; -1 for none. One tracking area for the table,
    /// rather than one per row view, since row views are reused as the
    /// table scrolls and would miss their enter and exit events.
    private(set) var hoveredRow = -1
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                          .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoveredRow(-1)
    }

    /// Scrolling moves rows under a still pointer.
    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        updateHover()
    }

    /// Finds the row under the pointer now: after it moves, the table
    /// scrolls, or rows are inserted or removed.
    func updateHover() {
        guard let window else { return setHoveredRow(-1) }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let inside = visibleRect.contains(point) && point.y >= visibleRect.minY + stickyInset
        setHoveredRow(inside ? row(at: point) : -1)
    }

    private func setHoveredRow(_ row: Int) {
        guard row != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < numberOfRows {
            (rowView(atRow: hoveredRow, makeIfNecessary: false) as? FileRowView)?.isHovered = false
        }
        hoveredRow = row
        if row >= 0 {
            (rowView(atRow: row, makeIfNecessary: false) as? FileRowView)?.isHovered = true
        }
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

/// One tree row (ADR 0036): disclosure chevron and folder icon for a
/// folder, the name alone for a file (no file type icons), small badges, a file's size and, at the right
/// edge, the git status letter in dim grey. Names are muted except the
/// active row's, which is in the full text colour. Depth shows by
/// indentation, with a faint one-point guide line per level.
final class FileCellView: NSTableCellView {
    private let chevron = NSButton()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badges = NSStackView()
    /// A file's size, dimmed; empty for folders. The name truncates before it.
    private let sizeLabel = NSTextField(labelWithString: "")
    /// The git status letter (M, A, U, D, R, !) for a file, or a dot for a
    /// folder with changes inside, in the status's colour.
    private let gitLabel = NSTextField(labelWithString: "")
    private var gitStatus: GitFileStatus?
    private let spinner = NSProgressIndicator()
    private var leading: NSLayoutConstraint!
    private var trailing: NSLayoutConstraint!
    /// The name's leading edge: after the folder icon for a folder, where
    /// the icon would be for a file.
    private var labelAfterIcon: NSLayoutConstraint!
    private var labelAfterChevron: NSLayoutConstraint!
    private var onToggle: (() -> Void)?
    private var row: FileRow?

    /// Indentation per level, in points.
    static let indent: CGFloat = 12
    /// The chevron's distance from the cell's leading edge at depth 0.
    static let inset: CGFloat = 10
    static let chevronWidth: CGFloat = 14
    /// The git column's width and font.
    private static let gitWidth: CGFloat = 10
    private static let gitFont = PaneStyle.chromeNSFont(size: 10.5)
    /// The empty space right of a folder's dot, centred in the git column,
    /// taken off the inset so the dot itself ends at it.
    private static let dotMargin: CGFloat = {
        let character = Array("•".utf16)
        var glyph = CGGlyph()
        guard CTFontGetGlyphsForCharacters(gitFont as CTFont, character, &glyph, 1) else { return 0 }
        return (gitWidth - gitFont.boundingRect(forCGGlyph: glyph).width) / 2
    }()

    /// Space between a folder's git dot and the cell's right edge. The
    /// letters are centred in the same column, and sizes end before it.
    var trailingInset: CGFloat = 0 {
        didSet { if trailingInset != oldValue { trailing.constant = Self.dotMargin - trailingInset } }
    }

    /// The row the tree shows as current (its selected row, which follows
    /// the editor's tab): its name is in the full text colour, every
    /// other name muted. Set by `FileRowView` and `StickyFolderRow`.
    var isActive = false {
        didSet { if isActive != oldValue { applyColors() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        chevron.isBordered = false
        chevron.bezelStyle = .inline
        chevron.imagePosition = .imageOnly
        chevron.contentTintColor = .tertiaryLabelColor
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
        sizeLabel.font = PaneStyle.chromeNSFont(size: 10)
        sizeLabel.alignment = .right
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        sizeLabel.setContentHuggingPriority(.required, for: .horizontal)
        gitLabel.font = Self.gitFont
        gitLabel.alignment = .center
        gitLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        gitLabel.setContentHuggingPriority(.required, for: .horizontal)

        for view in [chevron, icon, label, badges, gitLabel, sizeLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        leading = chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset)
        trailing = gitLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: Self.dotMargin)
        labelAfterIcon = label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4)
        labelAfterChevron = label.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 3)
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
            labelAfterIcon,
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            badges.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 4),
            badges.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -4),
            badges.centerYAnchor.constraint(equalTo: centerYAnchor),
            sizeLabel.trailingAnchor.constraint(equalTo: gitLabel.leadingAnchor, constant: -6),
            sizeLabel.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
            // A fixed column, so the letters line up whether a row has one.
            gitLabel.widthAnchor.constraint(equalToConstant: Self.gitWidth),
            trailing,
            gitLabel.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ row: FileRow, isFavorite: Bool, git: GitFileStatus? = nil, toggle: @escaping () -> Void) {
        onToggle = toggle
        self.row = row
        gitStatus = git
        gitLabel.stringValue = git.map { row.isDirectory ? "•" : $0.letter } ?? ""
        gitLabel.toolTip = git.map { row.isDirectory ? "Contains \($0.label.lowercased()) files" : $0.label }
        leading.constant = Self.inset + CGFloat(row.depth) * Self.indent
        chevron.isHidden = !row.isDirectory
        chevron.image = NSImage(systemSymbolName: row.isExpanded ? "chevron.down" : "chevron.right",
                                accessibilityDescription: row.isExpanded ? "Collapse" : "Expand")?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .medium))

        // Folders keep their icon; files have none (ADR 0036).
        icon.isHidden = !row.isDirectory
        icon.image = row.isDirectory ? FileIcon.image(for: row.name, isDirectory: true, isExpanded: row.isExpanded) : nil
        labelAfterIcon.isActive = row.isDirectory
        labelAfterChevron.isActive = !row.isDirectory
        needsDisplay = true
        applyColors()
        alphaValue = row.isIgnored ? 0.5 : 1
        toolTip = git.map { "\(row.path) — \($0.label)" } ?? row.path
        sizeLabel.stringValue = row.size.map(Self.formatSize) ?? ""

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

    /// The indent guides: a one-point line in `PaneStyle.dividerColor`
    /// under each ancestor folder's chevron, top to bottom of the row, so
    /// the lines of consecutive rows join up.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let row, row.depth > 0 else { return }
        PaneStyle.dividerColor.setFill()
        let scale = window?.backingScaleFactor ?? 2
        for level in 0..<row.depth {
            let x = Self.inset + CGFloat(level) * Self.indent + Self.chevronWidth / 2
            let pixelX = (x * scale).rounded() / scale
            NSRect(x: pixelX, y: 0, width: 1, height: bounds.height).fill()
        }
    }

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
        chevron.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .tertiaryLabelColor
        label.attributedStringValue = Self.title(row, emphasized: emphasized, isActive: isActive)
        gitLabel.textColor = emphasized ? .alternateSelectedControlTextColor : .tertiaryLabelColor
        sizeLabel.textColor = emphasized ? .alternateSelectedControlTextColor : .tertiaryLabelColor
    }

    /// Finder-style sizes ("0 bytes", "4 KB", "1.2 MB"), in decimal units
    /// as Finder shows them.
    private static func formatSize(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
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

    /// The name, muted unless the row is the active one. Git status shows only as the letter at the row's end,
    /// not in the name's colour (ADR 0036).
    private static func title(_ row: FileRow, emphasized: Bool, isActive: Bool) -> NSAttributedString {
        let font = PaneStyle.chromeNSFont(size: 12)
        let color: NSColor = emphasized ? .alternateSelectedControlTextColor
                                        : isActive ? .labelColor : .secondaryLabelColor
        return NSAttributedString(string: row.name, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
        ])
    }
}

/// A tree row's background: the selection is a rounded wash of the accent
/// (`PaneStyle`) rather than the system's solid highlight, and the row's
/// contents keep their normal colours on it. The row under the pointer
/// gets a lighter wash from edge to edge of the pane (`FileTableView`
/// tracks which row that is).
final class FileRowView: NSTableRowView {
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    /// The selected row's name is the one in the full text colour.
    override var isSelected: Bool {
        didSet { if isSelected != oldValue { updateCells() } }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? FileCellView)?.isActive = isSelected
    }

    private func updateCells() {
        for case let cell as FileCellView in subviews { cell.isActive = isSelected }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isHovered else { return }
        PaneStyle.hoverColor.setFill()
        bounds.fill()
    }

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
