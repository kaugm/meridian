import AppKit
import SwiftUI

/// One row of a status bar menu: a choice that runs `action` and closes
/// the menu, with a checkmark when it is the current one. A row can carry
/// a `detail` at its right edge (a date, "↑ 1 ↓ 2"), and an info row
/// (`StatusMenuItem.info`) only reports: it can't be chosen or highlighted,
/// so popups can show more than their choices in the same look.
struct StatusMenuItem: Identifiable {
    let title: String
    var detail: String?
    var isChecked = false
    var isEnabled = true
    /// Reports rather than offers a choice.
    var isInfo = false
    /// Tells apart rows with the same title in different sections.
    var key: String?
    let action: @MainActor () -> Void

    var id: String { key ?? title }

    /// A row that only shows `title` (and `detail`), in the secondary colour.
    static func info(_ title: String, detail: String? = nil, key: String? = nil) -> StatusMenuItem {
        StatusMenuItem(title: title, detail: detail, isInfo: true, key: key ?? "info:" + title) {}
    }
}

/// A run of rows under an optional heading; sections are divided by a
/// hairline, as a menu's groups are.
struct StatusMenuSection: Identifiable {
    var title: String?
    let items: [StatusMenuItem]

    var id: String { (title ?? "") + items.map(\.title).joined(separator: "|") }
}

/// A status bar item that opens a `StatusMenuPopup` above the bar. The
/// status bar's menus used to be SwiftUI `Menu`s, which macOS draws as
/// system menus: they drop down over the status bar and past the
/// window's edge, with the system's large corner radius. This keeps the
/// menu inside the window, just above the bar, with small corners.
struct StatusMenuButton<Label: View>: View {
    /// Built when the menu opens, so the checkmarks show the current state.
    let sections: @MainActor () -> [StatusMenuSection]
    /// Work to finish before the menu opens (reading the branch list), so
    /// it opens with current rows rather than changing under the pointer.
    var prepare: (@MainActor () async -> Void)?
    /// Where the popup lines up; pass one to open the same popup from
    /// elsewhere (a menu command), else the button keeps its own.
    var anchor: StatusMenuAnchor?
    @ViewBuilder let label: () -> Label

    @State private var ownAnchor = StatusMenuAnchor()

    init(sections: @escaping @MainActor () -> [StatusMenuSection],
         prepare: (@MainActor () async -> Void)? = nil,
         anchor: StatusMenuAnchor? = nil,
         @ViewBuilder label: @escaping () -> Label) {
        self.sections = sections
        self.prepare = prepare
        self.anchor = anchor
        self.label = label
    }

    var body: some View {
        let anchor = anchor ?? ownAnchor
        Button {
            StatusMenuPopup.open(from: anchor, sections: sections, prepare: prepare)
        } label: {
            label()
        }
        .background(StatusMenuAnchorView(anchor: anchor))
    }
}

/// Holds the AppKit view behind a `StatusMenuButton`, so the popup can
/// find the button's place in its window.
@MainActor
final class StatusMenuAnchor {
    weak var view: NSView?
}

/// A plain view under the button's label that reports itself to the anchor.
private struct StatusMenuAnchorView: NSViewRepresentable {
    let anchor: StatusMenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

// MARK: Popup

/// The open status bar menu: a borderless child window of the project
/// window, placed a few points above the status bar and clamped inside
/// the window's frame. Only one is open at a time. It closes on a click
/// outside it, Escape, a choice, or when the window resigns key, resizes
/// or closes. Up and Down move the highlight and Return chooses, as in a
/// menu.
@MainActor
final class StatusMenuPopup {
    /// The gap between the status bar's top edge and the menu.
    static let gap: CGFloat = 4
    /// The least distance between the menu and the window's side edges.
    static let margin: CGFloat = 6
    static let cornerRadius: CGFloat = 6

    private static var current: StatusMenuPopup?

    private let panel: NSPanel
    private let model: StatusMenuModel
    private weak var parent: NSWindow?
    private weak var anchor: NSView?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    /// Opens the menu above `anchor` once `prepare` is done, or closes it
    /// when that anchor's menu is already open.
    static func open(from anchor: StatusMenuAnchor, sections: @escaping @MainActor () -> [StatusMenuSection],
                     prepare: (@MainActor () async -> Void)?) {
        guard let prepare, current?.anchor !== anchor.view else {
            toggle(from: anchor.view, sections: sections())
            return
        }
        Task { @MainActor in
            await prepare()
            toggle(from: anchor.view, sections: sections())
        }
    }

    /// Opens the menu above `anchor`, or closes it when that anchor's menu
    /// is already open (a second click on the item).
    static func toggle(from anchor: NSView?, sections: [StatusMenuSection]) {
        if let open = current {
            open.close()
            if open.anchor === anchor { return }
        }
        guard let anchor, let window = anchor.window else { return }
        current = StatusMenuPopup(anchor: anchor, window: window, sections: sections)
    }

    private init(anchor: NSView, window: NSWindow, sections: [StatusMenuSection]) {
        self.anchor = anchor
        self.parent = window
        model = StatusMenuModel(sections: sections)
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = window.effectiveAppearance
        panel.isReleasedWhenClosed = false

        let host = NSHostingView(rootView: StatusMenuView(model: model) { [weak self] item in
            self?.choose(item)
        })
        panel.contentView = host
        panel.setFrame(frame(for: host.fittingSize, anchor: anchor, in: window), display: true)
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        panel.invalidateShadow()
        startMonitoring(window)
    }

    /// The menu's frame in screen coordinates: its bottom edge `gap` above
    /// the status bar, its leading edge under the item's, moved in from
    /// the window's sides, and no taller than the window above the bar.
    private func frame(for size: NSSize, anchor: NSView, in window: NSWindow) -> NSRect {
        let window = window.frame
        let item = anchor.window?.convertToScreen(anchor.convert(anchor.bounds, to: nil)) ?? .zero
        let bottom = window.minY + StatusBar.height + Self.gap
        let height = min(size.height, window.maxY - bottom - Self.margin)
        let width = min(size.width, window.width - 2 * Self.margin)
        let x = (item.minX - 8).clamped(to: (window.minX + Self.margin)...(window.maxX - Self.margin - width))
        return NSRect(x: x, y: bottom, width: width, height: height)
    }

    private func choose(_ item: StatusMenuItem) {
        guard item.isEnabled, !item.isInfo else { return }
        close()
        item.action()
    }

    private func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if Self.current === self { Self.current = nil }
    }

    // MARK: Events

    private func startMonitoring(_ window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown,
                                                             .otherMouseDown, .keyDown]) { [weak self] event in
            // NSEvent isn't Sendable, so the handler answers whether to pass it on.
            let passes = MainActor.assumeIsolated { self?.passes(event) ?? true }
            return passes ? event : nil
        }
        let names: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didResignKeyNotification, window),
            (NSWindow.didResizeNotification, window),
            (NSWindow.willCloseNotification, window),
            (NSApplication.didResignActiveNotification, NSApp),
        ]
        for (name, object) in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    /// Clicks in the menu go through; a click on its own item is left to
    /// the item's button, which toggles the menu shut; any other click
    /// closes it and goes on to what was clicked.
    private func passes(_ event: NSEvent) -> Bool {
        if event.type == .keyDown { return passesKey(event) }
        if event.window === panel { return true }
        if let anchor, event.window === anchor.window,
           anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
            return true
        }
        close()
        return true
    }

    /// Escape, the arrows and Return work the menu and stop there; any
    /// other key closes it and goes on.
    private func passesKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: close()                                   // Escape
        case 125: model.moveHighlight(by: 1)              // Down
        case 126: model.moveHighlight(by: -1)             // Up
        case 36, 76:                                       // Return, Enter
            if let item = model.highlightedItem { choose(item) } else { close() }
        default:
            close()
            return true
        }
        return false
    }
}

// MARK: Content

/// The highlighted row, shared by the pointer and the arrow keys.
@MainActor @Observable
final class StatusMenuModel {
    let sections: [StatusMenuSection]
    var highlighted: String?

    init(sections: [StatusMenuSection]) {
        self.sections = sections
    }

    private var enabledItems: [StatusMenuItem] {
        sections.flatMap(\.items).filter { $0.isEnabled && !$0.isInfo }
    }

    var highlightedItem: StatusMenuItem? {
        enabledItems.first { $0.id == highlighted }
    }

    func moveHighlight(by step: Int) {
        let items = enabledItems
        guard !items.isEmpty else { return }
        let index = items.firstIndex { $0.id == highlighted }
        let next = index.map { ($0 + step + items.count) % items.count } ?? (step > 0 ? 0 : items.count - 1)
        highlighted = items[next].id
    }
}

/// The menu's rows, in the status bar's font on the pane background, with
/// a hairline border and small corners.
private struct StatusMenuView: View {
    let model: StatusMenuModel
    let choose: (StatusMenuItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    PaneStyle.divider.frame(height: 1).padding(.vertical, 4).padding(.horizontal, 4)
                }
                if let title = section.title {
                    Text(title)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 20, alignment: .leading)
                }
                ForEach(section.items) { item in
                    row(item)
                }
            }
        }
        .font(PaneStyle.chromeFont(size: StatusBar.fontSize))
        .padding(4)
        .frame(minWidth: 150, alignment: .leading)
        .fixedSize()
        .background(PaneStyle.background)
        .clipShape(RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius)
                .strokeBorder(PaneStyle.separator, lineWidth: 1)
        }
    }

    @ViewBuilder private func row(_ item: StatusMenuItem) -> some View {
        if item.isInfo { info(item) } else { choice(item) }
    }

    /// A row that only reports, aligned with the choices' titles.
    private func info(_ item: StatusMenuItem) -> some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 10)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 16)
            if let detail = item.detail {
                Text(detail).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func choice(_ item: StatusMenuItem) -> some View {
        Button {
            choose(item)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                    .opacity(item.isChecked ? 1 : 0)
                Text(item.title).lineLimit(1)
                Spacer(minLength: item.detail == nil ? 0 : 16)
                if let detail = item.detail {
                    Text(detail).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .foregroundStyle(item.isEnabled ? AnyShapeStyle(PaneStyle.text) : AnyShapeStyle(.tertiary))
            .background {
                if model.highlighted == item.id && item.isEnabled {
                    RoundedRectangle(cornerRadius: 3).fill(PaneStyle.selectedTab)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .onHover { inside in
            if inside { model.highlighted = item.id } else if model.highlighted == item.id { model.highlighted = nil }
        }
        .accessibilityAddTraits(item.isChecked ? .isSelected : [])
    }
}
