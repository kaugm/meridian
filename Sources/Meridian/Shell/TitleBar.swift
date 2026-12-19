import AppKit
import SwiftUI

/// The window's title bar, drawn by the window itself (the scene hides the
/// system's): an empty strip behind the traffic lights, on the same flat
/// background as everything else (ADR 0007). The editor's tabs are in the
/// `TabBar` under it (ADR 0045). It drags the window, and a double-click
/// zooms or minimizes it as the system setting says.
struct TitleBar: View {
    let window: NSWindow?
    /// The system title bar's height, from the safe area; zero in full
    /// screen, where the close, minimize and zoom buttons aren't shown, so
    /// the strip has nothing to hold and goes away.
    let systemHeight: CGFloat

    /// The height of AppKit's title bar, Claude Code's (ADR 0018), which
    /// `TrafficLights` sets and centres the window's buttons in.
    private static let buttonsHeight: CGFloat = 44
    /// How far the tab bar reaches up into that height, so the tabs sit
    /// closer to the window's buttons (ADR 0045). Less than the space above
    /// a tab in its row (8 points), so AppKit's title bar never covers a tab.
    private static let tabBarOverlap: CGFloat = 6

    var body: some View {
        TitleBarBackground(window: window)
            .frame(maxWidth: .infinity)
            .frame(height: systemHeight > 0 ? Self.buttonsHeight - Self.tabBarOverlap : 0)
            .background { TrafficLights(titleHeight: Self.buttonsHeight) }
    }
}

/// Makes AppKit's title bar `titleHeight` high and centres the close,
/// minimize and zoom buttons in it, `leadingInset` from the window's left
/// edge, as Claude Code's are (ADR 0018).
///
/// Moving the buttons alone failed on macOS 26: the zoom button goes back
/// to where AppKit lays it out in its title bar view. So, as Electron does
/// for Claude Code (`WindowButtonsProxy`), this first resizes the title
/// bar's container view to the full height, pinned to the window's top,
/// then places the buttons in it. AppKit resets both whenever it lays out
/// its title bar (resizing, key changes, leaving full screen), so the view
/// watches their frames and the window's size and redoes it each time.
/// Nothing is moved in full screen, where AppKit shows its own title bar.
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
        private var isPlacementScheduled = false

        private static let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        /// The close button's left edge, from the window's: Claude Code's.
        private static let leadingInset: CGFloat = 17
        /// From one button's left edge to the next's: AppKit's own.
        private static let spacing: CGFloat = 23

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            var watched: [NSView] = Self.kinds.compactMap { window.standardWindowButton($0) }
            if let container = window.standardWindowButton(.closeButton)?.superview?.superview {
                watched.append(container)
            }
            for view in watched {
                view.postsFrameChangedNotifications = true
                observe(NSView.frameDidChangeNotification, view)
            }
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observe(name, window)
            }
            place()
        }

        private func observe(_ name: Notification.Name, _ object: AnyObject) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.placeNowAndAfterLayout() }
            })
        }

        /// Places the buttons at once, so they don't flicker, and again
        /// once AppKit is done: marking the window edited (the dot in the
        /// close button) lays the buttons out one by one, and the zoom
        /// button was put back after its notification had been handled.
        private func placeNowAndAfterLayout() {
            place()
            guard !isPlacementScheduled else { return }
            isPlacementScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.isPlacementScheduled = false
                self?.place()
            }
        }

        /// Resizes the title bar container, then centres the buttons in
        /// it. Setting the same frames again posts nothing, so the frame
        /// notifications don't loop.
        private func place() {
            guard let window, titleHeight > 0, !window.styleMask.contains(.fullScreen),
                  let bar = window.standardWindowButton(.closeButton)?.superview,
                  let container = bar.superview, let frameView = container.superview
            else { return }
            var frame = container.frame
            frame.size.height = titleHeight
            frame.origin.y = frameView.isFlipped ? 0 : frameView.bounds.height - titleHeight
            if container.frame != frame { container.frame = frame }
            for (index, kind) in Self.kinds.enumerated() {
                guard let button = window.standardWindowButton(kind), let superview = button.superview else { continue }
                let size = button.frame.size
                let y = ((superview.bounds.height - size.height) / 2).rounded()
                let origin = NSPoint(x: Self.leadingInset + CGFloat(index) * Self.spacing, y: y)
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }

        isolated deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

/// The background of the drawn title bar: empty space there behaves like
/// the system's title bar, dragging the window on a drag and zooming or
/// minimizing it on a double-click.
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
