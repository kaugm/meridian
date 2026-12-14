import AppKit
import SwiftUI

/// The editor's part of the window's title bar, drawn by the window itself
/// (the scene hides the system's): the editor's tabs after the traffic
/// lights, on the same flat background as everything else (ADR 0007). The
/// side pane's title row continues the title bar over the pane. Empty
/// space drags the window, and a double-click there zooms or minimizes it
/// as the system setting says.
struct TitleBar: View {
    let project: ProjectModel
    /// The system title bar's height, from the safe area. The row is a
    /// little taller (`extraHeight`), and `TrafficLights` moves the close,
    /// minimize and zoom buttons down to its middle so the tabs still line
    /// up with them. Zero in full screen.
    let systemHeight: CGFloat

    /// Room left for the close, minimize and zoom buttons, plus a gap so
    /// the first tab doesn't crowd the zoom button.
    private static let trafficLightsWidth: CGFloat = 100
    /// Space before the first tab in full screen, and after the last tab.
    static let horizontalPadding: CGFloat = 16
    /// The row's height when the system reports none (full screen).
    static let minimumHeight: CGFloat = 32
    /// How much taller than the system's the title bar is, for more room
    /// around the 22-point tabs (ADR 0012).
    static let extraHeight: CGFloat = 6

    private var editor: EditorStore { project.editor }

    /// The title bar's height for a system title bar `systemHeight` high;
    /// the side pane's title row uses it too, so both line up.
    static func height(systemHeight: CGFloat) -> CGFloat {
        max(systemHeight, minimumHeight) + extraHeight
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(editor.tabs) { buffer in
                    EditorTab(buffer: buffer, isSelected: buffer.id == editor.selectedID,
                              select: { editor.select(buffer) },
                              keep: { buffer.isPreview = false },
                              close: { editor.requestClose(buffer) })
                        .draggable(buffer.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                            editor.move(id, before: buffer.id)
                            return true
                        }
                }
            }
            .padding(.trailing, Self.horizontalPadding)
            .frame(maxHeight: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.leading, systemHeight > 0 ? Self.trafficLightsWidth : Self.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height(systemHeight: systemHeight))
        .background { TitleBarBackground(window: project.window) }
        .background {
            if systemHeight > 0 {
                TrafficLights(titleHeight: Self.height(systemHeight: systemHeight))
            }
        }
    }
}

/// Centres the window's close, minimize and zoom buttons in a title bar
/// taller than the system's (`TitleBar.extraHeight`). AppKit puts them
/// back whenever it lays out its own title bar (resizing, key changes), so
/// the view watches the buttons' frames and moves them again each time.
/// The shift is a few points, which keeps the buttons inside AppKit's title
/// bar view, where they still get clicks.
struct TrafficLights: NSViewRepresentable {
    let titleHeight: CGFloat

    func makeNSView(context: Context) -> Placer {
        Placer()
    }

    func updateNSView(_ view: Placer, context: Context) {
        view.titleHeight = titleHeight
    }

    /// Finds the buttons once it is in a window, and re-places them.
    final class Placer: NSView {
        var titleHeight: CGFloat = 0 {
            didSet { if titleHeight != oldValue { place() } }
        }
        private var observers: [NSObjectProtocol] = []

        private static let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for kind in Self.kinds {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.postsFrameChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification, object: button, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            place()
        }

        /// Moves each button so its centre sits `titleHeight / 2` below the
        /// top of the window. Setting the same origin again posts nothing,
        /// so the frame notifications don't loop.
        private func place() {
            guard let window, titleHeight > 0 else { return }
            for kind in Self.kinds {
                guard let button = window.standardWindowButton(kind), let bar = button.superview else { continue }
                let fromTop = (titleHeight - button.frame.height) / 2
                let y = bar.isFlipped ? fromTop : bar.bounds.height - fromTop - button.frame.height
                let origin = NSPoint(x: button.frame.origin.x, y: max(0, y))
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }

        isolated deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

/// The background of the drawn title bar (the editor's tabs and the side
/// pane's title row): empty space there behaves like the system's title
/// bar, dragging the window on a drag and zooming or minimizing it on a
/// double-click.
struct TitleBarBackground: View {
    let window: NSWindow?

    var body: some View {
        PaneStyle.background
            .gesture(WindowDragGesture())
            .simultaneousGesture(TapGesture(count: 2).onEnded { Self.doubleClick(window) })
            .allowsWindowActivationEvents(true)
    }

    /// What a double-click on a title bar does, per System Settings › Desktop
    /// & Dock (`AppleActionOnDoubleClick`): zoom by default.
    private static func doubleClick(_ window: NSWindow?) {
        guard let window else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }
}

/// One editor tab: the file's type icon and name. The selected tab sits on
/// a rounded wash of the accent; the others have none and read as plain
/// title bar text. Preview tabs are
/// italic; a dot marks unsaved changes and turns into the close button on
/// hover.
private struct EditorTab: View {
    let buffer: Buffer
    let isSelected: Bool
    let select: () -> Void
    let keep: () -> Void
    let close: () -> Void

    @State private var hovering = false

    private static let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        HStack(spacing: 5) {
            FileIconView(name: buffer.name)
            Text(buffer.name)
                .italic(buffer.isPreview)
                .lineLimit(1)
                .foregroundStyle(isSelected ? .primary : .secondary)
            closeButton
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 22)
        .background {
            if isSelected {
                Self.shape.fill(PaneStyle.selectedTab)
            }
        }
        .contentShape(Self.shape)
        .onTapGesture(count: 2, perform: keep)
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(buffer.path)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    /// The close button, a dot while there are unsaved changes. It keeps its
    /// space when hidden so tabs don't shift on hover.
    private var closeButton: some View {
        Button(action: close) {
            Group {
                if buffer.isDirty && !hovering {
                    Circle().frame(width: 6, height: 6)
                } else {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
            }
            .frame(width: 14, height: 14)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .opacity(hovering || buffer.isDirty ? 1 : 0)
        .help(buffer.isDirty ? "Unsaved changes. Close Tab" : "Close Tab")
        .accessibilityLabel(buffer.isDirty ? "Close \(buffer.name), unsaved changes" : "Close \(buffer.name)")
    }
}
