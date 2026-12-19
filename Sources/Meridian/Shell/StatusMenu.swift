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
    /// Deletes or discards: drawn in the error colour.
    var isDestructive = false
    /// Tells apart rows with the same title in different sections.
    var key: String?
    /// A symbol in the checkmark column (a problem's severity), in its colour.
    var icon: (systemName: String, color: Color)?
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
    /// Opens under the control (a pane's pop-up) rather than above the
    /// status bar.
    var dropsDown = false
    @ViewBuilder let label: () -> Label

    @State private var ownAnchor = StatusMenuAnchor()

    init(sections: @escaping @MainActor () -> [StatusMenuSection],
         prepare: (@MainActor () async -> Void)? = nil,
         anchor: StatusMenuAnchor? = nil,
         dropsDown: Bool = false,
         @ViewBuilder label: @escaping () -> Label) {
        self.sections = sections
        self.prepare = prepare
        self.anchor = anchor
        self.dropsDown = dropsDown
        self.label = label
    }

    var body: some View {
        let anchor = anchor ?? ownAnchor
        Button {
            StatusMenuPopup.open(from: anchor, sections: sections, prepare: prepare, dropsDown: dropsDown)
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
struct StatusMenuAnchorView: NSViewRepresentable {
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

/// The open popup: a borderless child window of the project window in
/// the status bar menus' look (6 pt corners, hairline border, the status
/// bar's font), kept inside the window's frame and above the status bar.
/// Every popup in the app uses it (ADR 0022): status bar menus, pane
/// pop-up controls, right-click menus (`ContextMenus`) and richer
/// popups such as the Plan popup (`present`). Only one is open at a time.
/// It closes on a click outside it, Escape, a choice, or when the window
/// resigns key, resizes or closes. In a menu, Up and Down move the
/// highlight and Return chooses.
@MainActor
final class StatusMenuPopup {
    /// The gap between the status bar's top edge and the menu.
    static let gap: CGFloat = 4
    /// The least distance between the menu and the window's side edges.
    static let margin: CGFloat = 6
    static let cornerRadius: CGFloat = 6

    /// Where a popup hangs.
    enum Placement {
        /// Its bottom edge `gap` above the status bar, its leading edge
        /// under the item's: a status bar menu.
        case statusBar(NSView)
        /// Just under the control, leading edges aligned, or above it when
        /// there is no room: a pane's pop-up control.
        case below(NSView)
        /// Its top-left corner at a point in window coordinates, or its
        /// bottom-left when there is no room below: a right-click menu.
        case point(NSPoint)
        /// Above the status bar at the window's trailing side: a popup with
        /// no item to hang from (the Plan popup; the side pane is there).
        case trailing
        /// In the middle of the window: the Power Menu (ADR 0041).
        case center
    }

    private static var current: StatusMenuPopup?

    private let panel: PopupPanel
    private let model: StatusMenuModel?
    private let id: String?
    private weak var parent: NSWindow?
    private weak var anchor: NSView?
    private var onClose: (@MainActor () -> Void)?
    private var onKey: (@MainActor (NSEvent) -> Bool)?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    /// Opens the menu above `anchor` once `prepare` is done, or closes it
    /// when that anchor's menu is already open.
    static func open(from anchor: StatusMenuAnchor, sections: @escaping @MainActor () -> [StatusMenuSection],
                     prepare: (@MainActor () async -> Void)?, dropsDown: Bool = false) {
        guard let prepare, current?.anchor !== anchor.view else {
            toggle(from: anchor.view, sections: sections(), dropsDown: dropsDown)
            return
        }
        Task { @MainActor in
            await prepare()
            toggle(from: anchor.view, sections: sections(), dropsDown: dropsDown)
        }
    }

    /// Opens the menu above `anchor` (under it when `dropsDown`), or
    /// closes it when that anchor's menu is already open (a second click
    /// on the item).
    static func toggle(from anchor: NSView?, sections: [StatusMenuSection], dropsDown: Bool = false) {
        if let open = current {
            open.close()
            if open.anchor === anchor { return }
        }
        guard let anchor, let window = anchor.window else { return }
        current = StatusMenuPopup(window: window, placement: dropsDown ? .below(anchor) : .statusBar(anchor),
                                  anchor: anchor, sections: sections, onClose: nil)
    }

    /// A right-click menu at `point` (window coordinates). `onClose` runs
    /// once it closes, after a chosen row's action.
    static func showMenu(_ sections: [StatusMenuSection], at point: NSPoint, in window: NSWindow,
                         onClose: (@MainActor () -> Void)? = nil) {
        current?.close()
        guard sections.contains(where: { !$0.items.isEmpty }) else {
            onClose?()
            return
        }
        current = StatusMenuPopup(window: window, placement: .point(point), anchor: nil,
                                  sections: sections, onClose: onClose)
    }

    /// Shows `content` in a popup of `size` (shrunk to fit the window),
    /// replacing any open one; it takes the keyboard, so it can hold text
    /// fields. `onKey` sees each key first, Escape included, and answers
    /// whether it used it. `onClose` runs when it closes by itself (outside click,
    /// Escape) or through `dismiss`.
    static func present<Content: View>(id: String, in window: NSWindow, size: NSSize, placement: Placement = .trailing,
                                       onKey: (@MainActor (NSEvent) -> Bool)? = nil,
                                       onClose: @escaping @MainActor () -> Void,
                                       @ViewBuilder content: () -> Content) {
        if current?.id == id { return }
        current?.close()
        current = StatusMenuPopup(window: window, placement: placement, size: size, id: id,
                                  content: AnyView(content()), onClose: onClose)
        current?.onKey = onKey
    }

    /// Closes the popup `present` opened with `id`, if it is still open.
    static func dismiss(id: String) {
        if let open = current, open.id == id { open.close() }
    }

    /// Whether `window` is one of these popups (right-clicks in it are
    /// its own).
    static func isPopup(_ window: NSWindow?) -> Bool { window is PopupPanel }

    /// A menu of rows.
    private init(window: NSWindow, placement: Placement, anchor: NSView?, sections: [StatusMenuSection],
                 onClose: (@MainActor () -> Void)?) {
        let model = StatusMenuModel(sections: sections)
        self.model = model
        self.id = nil
        self.anchor = anchor
        self.parent = window
        self.onClose = onClose
        panel = Self.makePanel(for: window)
        // Rows laid out at their natural size give the size the popup wants;
        // when the window above the status bar is smaller, the rows scroll.
        let natural = NSHostingView(rootView: StatusMenuView(model: model, measuring: true) { _ in }).fittingSize
        let frame = Self.frame(for: natural, placement: placement, in: window)
        let host = NSHostingView(rootView: StatusMenuView(model: model, scrolls: frame.height < natural.height - 0.5) {
            [weak self] item in self?.choose(item)
        })
        panel.contentView = Self.fixed(host)
        show(frame: frame, in: window)
    }

    /// A popup of custom content, which can take the keyboard.
    private init(window: NSWindow, placement: Placement, size: NSSize, id: String, content: AnyView,
                 onClose: @escaping @MainActor () -> Void) {
        model = nil
        self.id = id
        self.parent = window
        self.onClose = onClose
        panel = Self.makePanel(for: window)
        panel.acceptsKey = true
        panel.contentView = Self.fixed(NSHostingView(rootView: PopupChrome { content }))
        show(frame: Self.frame(for: size, placement: placement, in: window), in: window)
        panel.makeKey()
    }

    private static func makePanel(for window: NSWindow) -> PopupPanel {
        let panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = window.effectiveAppearance
        panel.isReleasedWhenClosed = false
        return panel
    }

    /// Stops `host` from sizing the panel to its content. By default an
    /// `NSHostingView` sets its window's size and min/max size from the
    /// SwiftUI content, which undid the clamping in `frame(for:…)`: a long
    /// menu grew past the window's edges and down over the status bar.
    private static func fixed<V: View>(_ host: NSHostingView<V>) -> NSHostingView<V> {
        host.sizingOptions = []
        return host
    }

    private func show(frame: NSRect, in window: NSWindow) {
        panel.setFrame(frame, display: true)
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        panel.invalidateShadow()
        startMonitoring(window)
    }

    /// The popup's frame in screen coordinates: placed as `placement`
    /// says, then moved in from the window's sides and kept between the
    /// status bar (plus `gap`) and the window's top, no larger than that.
    private static func frame(for size: NSSize, placement: Placement, in window: NSWindow) -> NSRect {
        let bounds = window.frame
        let floor = bounds.minY + StatusBar.height + gap
        let ceiling = bounds.maxY - margin
        let width = min(size.width, bounds.width - 2 * margin)
        let height = min(size.height, ceiling - floor)
        func screenRect(_ view: NSView) -> NSRect {
            view.window?.convertToScreen(view.convert(view.bounds, to: nil)) ?? .zero
        }
        var x: CGFloat
        var y: CGFloat
        switch placement {
        case .statusBar(let anchor):
            x = screenRect(anchor).minX - 8
            y = floor
        case .below(let anchor):
            let item = screenRect(anchor)
            x = item.minX
            y = item.minY - gap - height
            if y < floor { y = item.maxY + gap }
        case .point(let point):
            let screen = window.convertPoint(toScreen: point)
            x = screen.x
            y = screen.y - height
            if y < floor { y = screen.y }
        case .trailing:
            x = bounds.maxX - margin - width
            y = floor
        case .center:
            x = (bounds.midX - width / 2).rounded()
            y = (bounds.midY - height / 2).rounded()
        }
        x = x.clamped(to: (bounds.minX + margin)...(bounds.maxX - margin - width))
        y = y.clamped(to: floor...max(floor, ceiling - height))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// Closes the menu, runs the row's action, then `onClose` (a table's
    /// clicked row stays set until the action has read it).
    private func choose(_ item: StatusMenuItem) {
        guard item.isEnabled, !item.isInfo else { return }
        let finish = onClose
        onClose = nil
        close()
        item.action()
        finish?()
    }

    private func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let hadKey = panel.isKeyWindow
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        // At once, so an action run next finds its window key.
        if hadKey { parent?.makeKey() }
        if Self.current === self { Self.current = nil }
        let finish = onClose
        onClose = nil
        finish?()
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
            (NSWindow.didResizeNotification, window),
            (NSWindow.willCloseNotification, window),
            (NSApplication.didResignActiveNotification, NSApp),
        ]
        for (name, object) in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.close() }
            })
        }
        // A popup that takes the keyboard makes its window resign key; only
        // a third window taking it closes the popup.
        for object in [window, panel] {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: object, queue: .main) { [weak self] _ in
                // Checked once the new key window is set.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.closeUnlessKey() }
                }
            })
        }
    }

    private func closeUnlessKey() {
        let key = NSApp.keyWindow
        if key !== panel && key !== parent { close() }
    }

    /// Clicks in the popup go through; a click on its own item is left to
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

    /// Escape closes the popup. In a menu, the arrows and Return work it
    /// and stop there, and any other key closes it and goes on; a custom
    /// popup gets its keys.
    private func passesKey(_ event: NSEvent) -> Bool {
        if let onKey, event.window === panel {
            // Keys that compose a character belong to the input method.
            if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return true }
            if onKey(event) { return false }
        }
        if event.keyCode == 53 {                           // Escape
            close()
            return false
        }
        guard let model else { return true }
        switch event.keyCode {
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

/// The popup's window: borderless, and able to take the keyboard only
/// when it holds custom content (a menu leaves it with the project window).
private final class PopupPanel: NSPanel {
    var acceptsKey = false
    override var canBecomeKey: Bool { acceptsKey }
}

/// A custom popup's frame: the pane background, small corners and a
/// hairline border, in the status bar's font, as the menus have.
struct PopupChrome<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .font(PaneStyle.chromeFont(size: StatusBar.fontSize))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PaneStyle.background)
            .clipShape(RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius)
                    .strokeBorder(PaneStyle.separator, lineWidth: 1)
            }
    }
}

/// A button in a popup: its title in the status bar's font with the
/// menus' 3 pt highlight on hover; `isProminent` draws it in the accent,
/// for the popup's main action.
struct PopupButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        PopupButtonBody(configuration: configuration, isProminent: isProminent)
    }

    private struct PopupButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let isProminent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .foregroundStyle(!isEnabled ? AnyShapeStyle(.tertiary)
                                 : isProminent ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(PaneStyle.text))
                .background {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(PaneStyle.selectedTab)
                        .opacity(isEnabled && (hovering || configuration.isPressed) ? 1 : 0)
                }
                .overlay {
                    if isProminent {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(PaneStyle.separator, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

// MARK: Content

/// The highlighted row, shared by the pointer and the arrow keys.
@MainActor @Observable
final class StatusMenuModel {
    let sections: [StatusMenuSection]
    var highlighted: String?
    /// The row the arrow keys last moved to, which a scrolling menu brings
    /// into view (the pointer only highlights rows already in view).
    var scrollTarget: String?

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
        scrollTarget = highlighted
    }
}

/// The menu's rows, in the status bar's font on the pane background, with
/// a hairline border and small corners. The popup measures it once with
/// `measuring` (rows at their natural size), then shows it filling the
/// panel; when the panel is shorter than the rows, they scroll.
private struct StatusMenuView: View {
    let model: StatusMenuModel
    /// Lays the rows out at their natural size, to measure the popup.
    var measuring = false
    /// The rows are taller than the window above the status bar allows.
    var scrolls = false
    let choose: (StatusMenuItem) -> Void

    var body: some View {
        content
            .font(PaneStyle.chromeFont(size: StatusBar.fontSize))
            .background(PaneStyle.background)
            .clipShape(RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius)
                    .strokeBorder(PaneStyle.separator, lineWidth: 1)
            }
    }

    @ViewBuilder private var content: some View {
        if measuring {
            rows.frame(minWidth: 150, alignment: .leading).fixedSize()
        } else if scrolls {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    rows
                }
                .onChange(of: model.scrollTarget) { _, target in
                    if let target { proxy.scrollTo(target) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            rows.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    PaneStyle.divider.frame(height: 1).padding(.vertical, 4).padding(.horizontal, 4)
                }
                if let title = section.title {
                    Text(title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 20, alignment: .leading)
                }
                ForEach(section.items) { item in
                    row(item).id(item.id)
                }
            }
        }
        .padding(4)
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
                if let icon = item.icon {
                    Image(systemName: icon.systemName)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(icon.color)
                        .frame(width: 10)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 10)
                        .opacity(item.isChecked ? 1 : 0)
                }
                Text(item.title).lineLimit(1)
                Spacer(minLength: item.detail == nil ? 0 : 16)
                if let detail = item.detail {
                    Text(detail).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .foregroundStyle(!item.isEnabled ? AnyShapeStyle(.tertiary)
                             : item.isDestructive ? AnyShapeStyle(Color(nsColor: Ayu.error.color))
                             : AnyShapeStyle(PaneStyle.text))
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
