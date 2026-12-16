import AppKit
import MeridianCore

/// The expanded folders pinned to the top of the file tree while it
/// scrolls (`StickyFolders` decides which), so a deep scroll still shows
/// where the visible rows live.
///
/// It floats over the table inside the scroll view, under the scroller,
/// and draws each folder with the tree's own `FileCellView` on the pane's
/// opaque background, so a header looks like the row it stands for. Rows
/// stack outermost first; the deepest can be pushed up by the row after
/// its folder's contents, sliding under the one above (the view clips).
/// A faint divider marks its bottom edge.
final class StickyFolderHeader: NSView {
    private(set) var rows: [StickyFolderRow] = []
    private let divider = Hairline()

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addSubview(divider)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Places `count` rows, reusing views, the last moved by `offset`, and
    /// returns them for the table to fill in.
    func layOut(count: Int, rowHeight: CGFloat, offset: CGFloat) -> [StickyFolderRow] {
        while rows.count < count { rows.append(StickyFolderRow()) }
        while rows.count > count { rows.removeLast().removeFromSuperview() }
        // Outer rows on top, so a pushed-up row slides under its parent.
        subviews = rows.reversed() + [divider]
        let pointer = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        for (slot, row) in rows.enumerated() {
            let y = CGFloat(slot) * rowHeight + (slot == count - 1 ? offset : 0)
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: rowHeight)
            // Rows move under a still pointer as the tree scrolls.
            row.isHovered = pointer.map { row.frame.contains($0) && bounds.contains($0) } ?? false
        }
        divider.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        return rows
    }

    /// The faint line under the headers.
    private final class Hairline: NSView {
        override func draw(_ dirtyRect: NSRect) {
            PaneStyle.dividerColor.setFill()
            bounds.fill()
        }
    }
}

/// One pinned folder: a `FileCellView` on an opaque background, with the
/// tree's hover and selection washes. A click goes to the folder's row
/// (`onClick`); the chevron still collapses it; right-click shows the
/// tree's menu for it.
final class StickyFolderRow: NSView {
    let cell = FileCellView()
    var onClick: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            cell.isActive = isSelected
            needsDisplay = true
        }
    }
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        cell.frame = bounds
        cell.autoresizingMask = [.width, .height]
        addSubview(cell)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        PaneStyle.backgroundColor.setFill()
        bounds.fill()
        if isHovered {
            PaneStyle.hoverColor.setFill()
            bounds.fill()
        }
        if isSelected {
            PaneStyle.accentWashColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) { onClick?() }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
}
