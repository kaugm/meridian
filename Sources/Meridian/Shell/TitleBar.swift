import AppKit
import SwiftUI

/// The window's title bar, drawn by the window itself (the scene hides the
/// system's): the editor's tabs after the traffic lights, on the same flat
/// background as everything else (ADR 0007), across the whole window; the
/// side pane floats below it as a card (ADR 0035). A line runs under it,
/// short of both ends, and the focused tab's stretch of that line is
/// coloured. Empty space drags the window, and a double-click there zooms
/// or minimizes it as the system setting says. At its right end are the
/// search control (`SearchField`, ADR 0015) and, while the side pane is
/// hidden, the `sidebar.right` button that brings it back; with the pane
/// showing, that button sits at the card's top right instead.
struct TitleBar: View {
    let project: ProjectModel
    let app: AppModel
    /// The system title bar's height, from the safe area; zero in full
    /// screen, where the close, minimize and zoom buttons aren't shown, so
    /// the tabs need no room for them.
    let systemHeight: CGFloat

    // Sizes measured from Claude Code's title bar (ADR 0018): 44 points
    // high, every control centred 22 points down, the close button 17
    // points from the window's left edge, the first control about 12
    // points after the zoom button and the last 14 from the right edge.

    /// The title bar's height, in and out of full screen. `TrafficLights`
    /// makes AppKit's title bar the same height, so the window's buttons
    /// are centred on the same line as everything drawn here.
    static let height: CGFloat = 44
    /// Where the first tab starts: the window buttons end 77 points in.
    private static let trafficLightsWidth: CGFloat = 88
    /// Space before the first tab in full screen, and after the last tab.
    static let horizontalPadding: CGFloat = 14
    /// The height of everything that sits in the title bar on a wash: the
    /// editor's tabs, the pane's mode and OpenTofu chips and the terminal
    /// switcher, so they line up across the editor and the pane. Claude
    /// Code's hover washes and segmented control are this high.
    static let itemHeight: CGFloat = 28
    /// The font size of those items' names.
    static let itemFontSize: CGFloat = 12.5
    /// Every icon-only control in the title bar (the search glass, the
    /// panel button) fits this square, so SF Symbols and drawn glyphs
    /// match in size. Two points over Claude Code's 16 (ADR 0019): at 16
    /// they read faint and small beside the tabs' names.
    static let iconSize: CGFloat = 18
    /// The colour of the icon-only buttons (the palette's caret button and the panel
    /// button): darker than `.secondary`, which left them faint against
    /// the tabs' text.
    static let iconColor = Color.primary.opacity(0.75)

    private var editor: EditorStore { project.editor }

    var body: some View {
        HStack(spacing: 10) {
            tabs
            SearchField(project: project, app: app)
            if !project.isSidePaneVisible {
                ActionButton(MeridianCommands.togglePane, ActionContext(app: app, project: project),
                             iconSize: TitleBar.iconSize)
                    .buttonStyle(.borderless)
                    .foregroundStyle(TitleBar.iconColor)
            }
        }
        .padding(.trailing, Self.controlsPadding)
        .padding(.leading, systemHeight > 0 ? Self.trafficLightsWidth : Self.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        // Behind the tabs, so the focused tab's underline covers its stretch.
        .background(alignment: .bottom) { separator }
        .background { TitleBarBackground(window: project.window) }
        .background { TrafficLights(titleHeight: Self.height) }
        .animation(.easeOut(duration: 0.15), value: project.files.isSearchOpen)
    }

    /// Space after the search control and pane button, as at the pane's
    /// top right, so the two right-hand edges line up: Claude Code's 14.
    static let controlsPadding: CGFloat = 14

    /// The share of the title bar's width the line under it spans, centred,
    /// so it stops short of both window edges (ADR 0035).
    private static let separatorWidthFraction: CGFloat = 0.95

    /// The line under the title bar, one point high in `PaneStyle.divider`.
    private var separator: some View {
        GeometryReader { geometry in
            PaneStyle.divider
                .frame(width: (geometry.size.width * Self.separatorWidthFraction).rounded(), height: 1)
                .frame(maxWidth: .infinity)
        }
        .frame(height: 1)
        .allowsHitTesting(false)
    }

    /// Space between tabs.
    private static let tabSpacing: CGFloat = 2

    /// The tabs, scrolling sideways when they don't fit. While the search
    /// field is open they shrink to their icons and take only the width
    /// those need, so the field fills the rest of the title bar (ADR 0019).
    private var tabs: some View {
        let compact = project.files.isSearchOpen
        let compactWidth = CGFloat(editor.tabs.count) * (TitleBar.itemHeight + Self.tabSpacing)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Self.tabSpacing) {
                ForEach(editor.tabs) { buffer in
                    EditorTab(buffer: buffer, isSelected: buffer.id == editor.selectedID, isCompact: compact,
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
            .padding(.trailing, compact ? 0 : Self.horizontalPadding)
            .frame(maxHeight: .infinity)
        }
        // Bounce (and so any sideways movement) only once the tabs overflow;
        // the modifier's default axis is vertical, which left this one free.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: compact ? compactWidth : .infinity, alignment: .leading)
    }
}

/// Makes AppKit's title bar `titleHeight` high and centres the close,
/// minimize and zoom buttons in it, `leadingInset` from the window's left
/// edge, so they sit on the same line as the tabs and icons drawn in the
/// title bar (ADR 0018).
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
                [weak self] _ in MainActor.assumeIsolated { self?.place() }
            })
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

/// One editor tab: the file's type icon, name and close button. The
/// selected tab is underlined in `PaneStyle.tabHighlight` along the line
/// under the title bar; the others are plain text (ADR 0035). Preview
/// tabs are italic; a dot in place of the close button marks unsaved
/// changes and turns back into it on hover. A compact tab (while the
/// search field is open) is the icon alone in a square, with the unsaved
/// dot in its corner; its tooltip still names the file.
private struct EditorTab: View {
    let buffer: Buffer
    let isSelected: Bool
    var isCompact = false
    let select: () -> Void
    let keep: () -> Void
    let close: () -> Void

    @State private var hovering = false

    private static let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        if isCompact {
            compactBody
        } else {
            fullBody
        }
    }

    private var compactBody: some View {
        FileIconView(name: buffer.name, size: FileIcon.size - 1)
            .frame(width: TitleBar.itemHeight, height: TitleBar.itemHeight)
            .overlay(alignment: .topTrailing) {
                if buffer.isDirty {
                    Circle().fill(.secondary).frame(width: 5, height: 5).offset(x: -4, y: 4)
                }
            }
            .contentShape(Self.shape)
            .modifier(TabUnderline(isSelected: isSelected))
            .onTapGesture(count: 2, perform: keep)
            .onTapGesture(perform: select)
            .help(buffer.path)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(buffer.isDirty ? "\(buffer.name), unsaved changes" : buffer.name)
            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private var fullBody: some View {
        HStack(spacing: 5) {
            FileIconView(name: buffer.name, size: FileIcon.size - 1)
            Text(buffer.name)
                .italic(buffer.isPreview)
                .lineLimit(1)
                .foregroundStyle(isSelected ? .primary : .secondary)
            closeButton
        }
        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: TitleBar.itemHeight)
        .contentShape(Self.shape)
        .modifier(TabUnderline(isSelected: isSelected))
        .onTapGesture(count: 2, perform: keep)
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(buffer.path)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    /// The close button, always shown; a dot while there are unsaved
    /// changes, back to the cross on hover.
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
        .help(buffer.isDirty ? "Unsaved changes. Close Tab" : "Close Tab")
        .accessibilityLabel(buffer.isDirty ? "Close \(buffer.name), unsaved changes" : "Close \(buffer.name)")
    }
}

/// Stretches a tab to the title bar's full height and, while it is the
/// selected one, draws its one-point underline at the bottom, where it
/// lies over the line under the title bar as a coloured stretch of it.
private struct TabUnderline: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if isSelected {
                    PaneStyle.tabHighlight.frame(height: 1)
                }
            }
    }
}
