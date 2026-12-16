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

    /// The background of every pane, the editor's included. In light mode
    /// a neutral grey of 0.987 on each sRGB channel, which ayu's 8-bit
    /// `#FCFCFC` can't state exactly (ADR 0010); in dark mode ayu's
    /// `editor.background`.
    static let backgroundColor = NSColor(name: nil) { appearance in
        appearance.isDark ? Ayu.rgba(Ayu.editorBackground.dark)
                          : NSColor(srgbRed: 0.987, green: 0.987, blue: 0.987, alpha: 1)
    }
    /// The editor's text (`editor.foreground`).
    static let textColor = Ayu.editorForeground.color
    /// The accent (`editorCursor.foreground`, `focusBorder`).
    static let accentColor = Ayu.cursor.color
    /// Behind selected rows and tabs (`list.activeSelectionBackground`);
    /// text on it stays in the normal text colour.
    static let accentWashColor = Ayu.listSelection.color
    /// Selected text in the editor (`editor.selectionBackground`).
    static let textSelectionColor = Ayu.selection.color
    /// The editor's current-line band, across the gutter and the text: in
    /// light mode sRGB (0.909, 0.917, 0.926), a cool grey that reads
    /// clearly on the 0.987 background without ayu's translucent blue; in dark mode
    /// ayu's `editor.lineHighlightBackground`.
    static let currentLineColor = NSColor(name: nil) { appearance in
        appearance.isDark ? Ayu.rgba(Ayu.lineHighlight.dark)
                          : NSColor(srgbRed: 0.909, green: 0.917, blue: 0.926, alpha: 1)
    }
    /// Line numbers, and the current line's.
    static let lineNumberColor = Ayu.lineNumber.color
    static let activeLineNumberColor = Ayu.lineNumberActive.color
    /// Hairlines (`panel.border`).
    static let separatorColor = Ayu.border.color
    /// The lines under the title bar and between the editor and the side
    /// pane (ADR 0012): sRGB 0.93 grey in light mode, so they show but stay
    /// faint; ayu's `panel.border` in dark mode.
    static let dividerColor = NSColor(name: nil) { appearance in
        appearance.isDark ? Ayu.rgba(Ayu.border.dark)
                          : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.93, alpha: 1)
    }

    // MARK: Fonts

    /// The font for names and figures in the window's chrome: editor and
    /// terminal tabs, file tree rows and the status bar. SF Mono, for a
    /// technical look that matches the editor; headings, banners and
    /// dialogs keep the system font so the window isn't monospaced
    /// throughout (ADR 0010). Sizes are about a point under the system
    /// font's, since SF Mono sets wider and taller.
    static func chromeNSFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// `chromeNSFont` for SwiftUI.
    static func chromeFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    // MARK: SwiftUI colours

    static let background = Color(nsColor: backgroundColor)
    static let text = Color(nsColor: textColor)
    static let separator = Color(nsColor: separatorColor)
    static let divider = Color(nsColor: dividerColor)
    static let accent = Color(nsColor: accentColor)
    /// Ayu's bright orange (its keyword colour), for the status bar's
    /// language name: brighter and redder than the gold `accent` in dark
    /// mode, so the file's language stands out from the grey items.
    static let orange = Color(nsColor: Ayu.keyword.color)
    /// The underline that marks the focused editor tab and the side
    /// pane's showing view, a stretch of the line under the title bar: the
    /// status bar language name's orange in light mode, ayu's blue
    /// (`entity.name`) in dark mode. The terminal's minimal prompt is drawn
    /// in it too (ADR 0036).
    static let tabHighlightColor = NSColor(name: nil) { appearance in
        appearance.isDark ? Ayu.rgba(Ayu.entity.dark) : Ayu.rgba(Ayu.keyword.light)
    }
    static let tabHighlight = Color(nsColor: tabHighlightColor)

    /// `tabHighlightColor` under `appearance` as `#RRGGBB`, for the
    /// terminal's minimal prompt, which the shell draws in true colour.
    static func promptColorHex(for appearance: NSAppearance) -> String {
        let color = tabHighlightColor.resolved(for: appearance)
        let channels = [color.redComponent, color.greenComponent, color.blueComponent]
        return "#" + channels.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }
    /// The fill behind the selected editor or terminal tab.
    static let selectedTab = Color(nsColor: accentWashColor)
    /// Behind a row under the pointer in the side pane (tree rows, the
    /// root folder, text search lines): the selection wash, lighter, across
    /// the row's whole width.
    static let hoverColor = NSColor(name: nil) { appearance in
        var resolved = accentWashColor
        appearance.performAsCurrentDrawingAppearance {
            resolved = accentWashColor.usingColorSpace(.sRGB) ?? accentWashColor
        }
        return resolved.withAlphaComponent(resolved.alphaComponent * 0.55)
    }
    static let hover = Color(nsColor: hoverColor)
}

extension NSAppearance {
    /// Whether this is a dark appearance (Dark Aqua or its high-contrast form).
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// The draggable divider between two side-by-side panes: a one-point line
/// in `PaneStyle.divider` (ADR 0012; ADR 0010 had hidden it) that takes
/// drags a few points either side of it, showing the resize pointer, and
/// it resizes
/// the pane on its `resizes` side: dragging away from that pane makes it
/// wider. The width is saved with the project state.
struct PaneSeparator: View {
    /// Which pane the separator resizes: the one before it or after it.
    enum Side { case leading, trailing }

    @Binding var width: Double
    let range: ClosedRange<Double>
    let resizes: Side
    let label: String
    /// The line's colour; `.clear` leaves only the grab area.
    var color: Color = PaneStyle.divider

    /// How far either side of the line a drag starts.
    private static let grabRadius: CGFloat = 3

    @State private var startWidth: Double?

    var body: some View {
        color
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

/// The draggable line between the side pane's mode content and the
/// terminal under it (ADR 0036): one point in `PaneStyle.divider`, like
/// the line between the editor and the pane, taking drags a few points
/// either side of it with the row-resize pointer. It sets the terminal's
/// share of the pane's height, which is saved with the project state, so
/// the split keeps its proportions as the window resizes.
struct PaneSplitter: View {
    /// The terminal's share of `total`.
    @Binding var fraction: Double
    /// The height being split, the line excluded.
    let total: CGFloat
    /// The shares the terminal may take in that height.
    let range: ClosedRange<Double>

    private static let grabRadius: CGFloat = 3

    @State private var startFraction: Double?

    var body: some View {
        PaneStyle.divider
            .frame(height: 1)
            .overlay {
                Color.clear
                    .frame(height: 1 + 2 * Self.grabRadius)
                    .contentShape(Rectangle())
                    .pointerStyle(.rowResize)
                    .gesture(drag)
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Terminal divider")
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                guard total > 0 else { return }
                let start = startFraction ?? fraction.clamped(to: range)
                startFraction = start
                // Dragging up makes the terminal taller.
                fraction = (start - Double(value.translation.height / total)).clamped(to: range)
            }
            .onEnded { _ in startFraction = nil }
    }
}

extension Comparable {
    /// The value, moved into `range` if it lies outside.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
