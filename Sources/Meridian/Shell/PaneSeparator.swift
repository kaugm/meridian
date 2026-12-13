import AppKit
import SwiftUI

/// The look shared by the window's panes: one flat background, faint
/// hairline separators and a single accent, so the editor, side pane and
/// terminal read as one clean surface (ADR 0006). The colours are ayu's
/// (`Ayu`): Ayu Light in light mode, Ayu Dark in dark mode.
///
/// The accent, ayu's orange-gold, marks what is active: the caret, the
/// active status bar icons and filter matches. Selected tabs and tree rows
/// get ayu's neutral list-selection wash instead. Each colour is dynamic,
/// with its own value for dark mode.
enum PaneStyle {
    // MARK: AppKit colours

    /// The background of every pane, the editor's included
    /// (`editor.background`).
    static let backgroundColor = Ayu.editorBackground.color
    /// The editor's text (`editor.foreground`).
    static let textColor = Ayu.editorForeground.color
    /// The accent (`editorCursor.foreground`, `focusBorder`).
    static let accentColor = Ayu.cursor.color
    /// Behind selected rows and tabs (`list.activeSelectionBackground`);
    /// text on it stays in the normal text colour.
    static let accentWashColor = Ayu.listSelection.color
    /// Selected text in the editor (`editor.selectionBackground`).
    static let textSelectionColor = Ayu.selection.color
    /// The editor's current-line band (`editor.lineHighlightBackground`).
    static let currentLineColor = Ayu.lineHighlight.color
    /// Line numbers, and the current line's.
    static let lineNumberColor = Ayu.lineNumber.color
    static let activeLineNumberColor = Ayu.lineNumberActive.color
    /// Hairlines (`panel.border`).
    static let separatorColor = Ayu.border.color

    // MARK: SwiftUI colours

    static let background = Color(nsColor: backgroundColor)
    static let text = Color(nsColor: textColor)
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
