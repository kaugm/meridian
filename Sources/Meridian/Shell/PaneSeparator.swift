import AppKit
import SwiftUI

/// The look shared by the window's panes: one flat, near-white background,
/// faint hairline separators and a single calm accent, a soft teal, so the
/// sidebar, editor and terminal read as one clean surface (ADR 0006).
///
/// The accent marks what is selected or active: the selected tab and tree
/// row (as a light wash), the active status bar icons, the caret, text
/// selection and filter matches. Everything else stays neutral. Each
/// colour is dynamic, with its own value for dark mode.
enum PaneStyle {
    // MARK: AppKit colours

    /// The background of every pane, the editor's included: white in light
    /// mode, a soft charcoal in dark mode.
    static let backgroundColor = NSColor(name: "MeridianBackground") { appearance in
        appearance.isDark ? NSColor(srgbRed: 0.118, green: 0.122, blue: 0.133, alpha: 1) : .white
    }
    /// The accent: a muted teal, calm next to the syntax colours.
    static let accentColor = NSColor(name: "MeridianAccent") { appearance in
        appearance.isDark ? NSColor(srgbRed: 0.40, green: 0.78, blue: 0.72, alpha: 1)
                          : NSColor(srgbRed: 0.16, green: 0.58, blue: 0.53, alpha: 1)
    }
    /// The accent as a light wash, behind selected rows and tabs; text on it
    /// stays in the normal text colour.
    static let accentWashColor = NSColor(name: "MeridianAccentWash") { appearance in
        accentColor.resolved(for: appearance).withAlphaComponent(appearance.isDark ? 0.26 : 0.17)
    }
    /// Selected text in the editor: a little stronger than the wash.
    static let textSelectionColor = NSColor(name: "MeridianTextSelection") { appearance in
        accentColor.resolved(for: appearance).withAlphaComponent(appearance.isDark ? 0.35 : 0.22)
    }
    /// The editor's current-line band: barely there.
    static let currentLineColor = NSColor(name: "MeridianCurrentLine") { appearance in
        accentColor.resolved(for: appearance).withAlphaComponent(appearance.isDark ? 0.08 : 0.05)
    }
    /// Hairlines: lighter than the system separator, which reads grey on white.
    static let separatorColor = NSColor(name: "MeridianSeparator") { appearance in
        appearance.isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.07)
    }

    // MARK: SwiftUI colours

    static let background = Color(nsColor: backgroundColor)
    static let separator = Color(nsColor: separatorColor)
    static let accent = Color(nsColor: accentColor)
    /// The fill behind the selected editor or terminal tab.
    static let selectedTab = Color(nsColor: accentWashColor)
}

extension NSAppearance {
    /// Whether this is a dark appearance (Dark Aqua or its high-contrast form).
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// The draggable hairline between two side-by-side panes. It is one point
/// wide on screen but takes drags a few points either side, and it resizes
/// the pane on its `resizes` side: dragging away from that pane makes it
/// wider. The width is saved with the project state.
struct PaneSeparator: View {
    /// Which pane the separator resizes: the one before it or after it.
    enum Side { case leading, trailing }

    @Binding var width: Double
    let range: ClosedRange<Double>
    let resizes: Side
    let label: String

    /// How far either side of the line a drag starts.
    private static let grabRadius: CGFloat = 3

    @State private var startWidth: Double?

    var body: some View {
        PaneStyle.separator
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 1 + 2 * Self.grabRadius)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(drag)
            }
            // Above the neighbouring panes, so the grab area overlapping
            // them gets the drag.
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = startWidth ?? width.clamped(to: range)
                startWidth = start
                let delta = resizes == .leading ? value.translation.width : -value.translation.width
                width = (start + delta).clamped(to: range).rounded()
            }
            .onEnded { _ in startWidth = nil }
    }
}

extension Comparable {
    /// The value, moved into `range` if it lies outside.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
