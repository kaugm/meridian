import AppKit
import SwiftUI

/// Right-click menus in the status bar popups' look (ADR 0022). AppKit
/// and SwiftUI context menus are system menus, with the system's large
/// corners, and they can cross the window's edge; this shows every
/// right-click (or Control-click) menu as a `StatusMenuPopup` at the
/// pointer instead.
///
/// One event monitor, installed at launch, does it for the whole app.
/// AppKit views keep building their menus as before (`menu(for:)`, menu
/// delegates); the monitor asks the clicked view and its superviews for
/// one and shows its items. SwiftUI views declare theirs with
/// `popupContextMenu` in place of `.contextMenu`. Field editors (search
/// and text fields) keep the system's text menu.
@MainActor
enum ContextMenus {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            // NSEvent isn't Sendable, so the handler answers whether it took the event.
            let handled = MainActor.assumeIsolated { show(for: event) }
            return handled ? nil : event
        }
    }

    /// Shows the menu for a right-click or Control-click, and answers
    /// whether there was one.
    private static func show(for event: NSEvent) -> Bool {
        if event.type == .leftMouseDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) != .control { return false }
        guard let window = event.window, !StatusMenuPopup.isPopup(window),
              let root = window.contentView?.superview ?? window.contentView else { return false }
        let point = event.locationInWindow
        var view = root.hitTest(root.superview?.convert(point, from: nil) ?? point)
        // AppKit's own menus first: the clicked view's or a superview's.
        while let current = view {
            if let text = current as? NSTextView, text.isFieldEditor { return false }
            if let menu = current.menu(for: event) {
                menu.delegate?.menuNeedsUpdate?(menu)
                current.willOpenMenu(menu, with: event)
                menu.update()
                let sections = StatusMenuSection.sections(from: menu, for: current)
                if sections.contains(where: { !$0.items.isEmpty }) {
                    menu.delegate?.menuWillOpen?(menu)
                    StatusMenuPopup.showMenu(sections, at: point, in: window) { [weak current] in
                        current?.didCloseMenu(menu, with: event)
                        menu.delegate?.menuDidClose?(menu)
                    }
                    return true
                }
            }
            view = current.superview
        }
        // Then the innermost SwiftUI region under the pointer.
        if let region = PopupMenuRegion.innermost(at: point, in: window), let sections = region.sections?() {
            StatusMenuPopup.showMenu(sections, at: point, in: window)
            return true
        }
        return false
    }
}

// MARK: - Sections from menus and actions

@MainActor
extension StatusMenuSection {
    /// An AppKit menu's items as popup sections: separators and section
    /// headers start a section; a chosen row sends the item's action as
    /// the menu would, an item without a target to `responder`'s chain
    /// (the clicked view's, as for a context menu). Submenus are left out (they come only from AppKit's
    /// stock text menu: Spelling, Services and the like).
    static func sections(from menu: NSMenu, for responder: NSResponder? = nil) -> [StatusMenuSection] {
        var sections: [StatusMenuSection] = []
        var title: String?
        var items: [StatusMenuItem] = []
        func flush() {
            if !items.isEmpty { sections.append(StatusMenuSection(title: title, items: items)) }
            items = []
            title = nil
        }
        for (index, item) in menu.items.enumerated() where !item.isHidden {
            if item.isSeparatorItem {
                flush()
            } else if item.isSectionHeader {
                flush()
                title = item.title
            } else if !item.hasSubmenu, let action = item.action, !item.title.isEmpty {
                let isDestructive = (item.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil)
                                     as? NSColor) == .systemRed
                items.append(StatusMenuItem(
                    title: item.title, detail: shortcut(of: item), isChecked: item.state == .on,
                    isEnabled: item.isEnabled, isDestructive: isDestructive, key: "\(index):\(item.title)"
                ) { [weak responder] in
                    if item.target == nil, responder?.tryToPerform(action, with: item) == true { return }
                    _ = NSApp.sendAction(action, to: item.target, from: item)
                })
            }
        }
        flush()
        return sections
    }

    /// A menu item's key equivalent as menus print it (⌘K).
    private static func shortcut(of item: NSMenuItem) -> String? {
        guard !item.keyEquivalent.isEmpty else { return nil }
        let modifiers = item.keyEquivalentModifierMask
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch item.keyEquivalent {
        case "\r": text += "↩"
        case "\u{8}", "\u{7f}": text += "⌫"
        default: text += item.keyEquivalent.uppercased()
        }
        return text
    }

    /// Actions as popup sections, `nil` dividing them, as `ActionMenuItems`
    /// lays them out in the menu bar: each with its shortcut, checkmark and
    /// enabled state.
    static func sections(for actions: [MeridianAction?], _ context: ActionContext) -> [StatusMenuSection] {
        var sections: [StatusMenuSection] = []
        var items: [StatusMenuItem] = []
        for action in actions + [nil] {
            guard let action else {
                if !items.isEmpty { sections.append(StatusMenuSection(items: items)) }
                items = []
                continue
            }
            items.append(StatusMenuItem(
                title: action.title(context), detail: action.shortcutDescription,
                isChecked: action.isChecked?(context) ?? false, isEnabled: action.enabled(in: context),
                key: action.id
            ) { action.perform(context) })
        }
        return sections
    }
}

// MARK: - SwiftUI

extension View {
    /// A right-click menu shown as a status bar style popup at the pointer:
    /// use it in place of `.contextMenu`. `sections` is built when the menu
    /// opens. Where regions nest (a row in a pane), the innermost wins.
    func popupContextMenu(_ sections: @escaping @MainActor () -> [StatusMenuSection]) -> some View {
        background(PopupMenuRegionView(sections: sections))
    }
}

private struct PopupMenuRegionView: NSViewRepresentable {
    let sections: @MainActor () -> [StatusMenuSection]

    func makeNSView(context: Context) -> PopupMenuRegion {
        let view = PopupMenuRegion()
        view.sections = sections
        return view
    }

    func updateNSView(_ view: PopupMenuRegion, context: Context) {
        view.sections = sections
    }
}

/// The area of a SwiftUI view that has a `popupContextMenu`. It takes no
/// events itself (clicks go to the SwiftUI content); `ContextMenus` finds
/// it by position when a right-click has no AppKit menu.
final class PopupMenuRegion: NSView {
    var sections: (@MainActor () -> [StatusMenuSection])?

    private static let regions = NSHashTable<PopupMenuRegion>.weakObjects()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { Self.regions.remove(self) } else { Self.regions.add(self) }
    }

    /// The smallest visible region in `window` containing `point` (window
    /// coordinates): a row's menu rather than its pane's.
    static func innermost(at point: NSPoint, in window: NSWindow) -> PopupMenuRegion? {
        var best: (region: PopupMenuRegion, area: CGFloat)?
        for region in regions.allObjects where region.window === window && !region.isHiddenOrHasHiddenAncestor {
            let rect = region.convert(region.visibleRect, to: nil)
            guard !rect.isEmpty, rect.contains(point) else { continue }
            let area = rect.width * rect.height
            if best.map({ area < $0.area }) ?? true { best = (region, area) }
        }
        return best?.region
    }
}
