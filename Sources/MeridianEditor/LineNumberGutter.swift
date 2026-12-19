import AppKit

/// A mark in the gutter next to a line: git changes (06) as a bar,
/// problems (08, 11) as a coloured line number, and later fold controls (04).
public struct GutterMarker: Equatable {
    /// The 0-based line.
    public var line: Int
    public var color: NSColor
    /// What it means, for the tooltip.
    public var help: String?

    public init(line: Int, color: NSColor, help: String? = nil) {
        self.line = line
        self.color = color
        self.help = help
    }
}

/// The line-number column to the left of the editor.
///
/// It is a plain view beside the scroll view rather than an `NSRulerView`:
/// the text view's ruler machinery is TextKit 1 territory. It draws only the
/// layout fragments that are visible, so its cost doesn't grow with the
/// file, and it redraws when the clip view scrolls or the text changes.
/// It also draws the text view's current-line band behind its numbers, so
/// the band runs the editor's whole width rather than stopping at the text.
public final class LineNumberGutter: NSView {
    weak var textView: CodeTextView?
    /// Line starts, owned by `CodeEditorView`.
    var lineIndex = LineIndex()
    var currentLine = 0 { didSet { if currentLine != oldValue { needsDisplay = true } } }
    public var markers: [GutterMarker] = [] { didSet { needsDisplay = true } }
    /// Lines with problems (Phase 08): their numbers are drawn in the
    /// marker's colour (red for errors, yellow for warnings), bold, so a
    /// problem shows in the gutter without taking the git markers' column.
    public var problemMarkers: [GutterMarker] = [] {
        didSet { if problemMarkers != oldValue { needsDisplay = true } }
    }
    var font: NSFont = .monospacedDigitSystemFont(ofSize: 11, weight: .regular) { didSet { needsDisplay = true } }
    /// Matches the text view's background; the app sets its theme's colour.
    public var backgroundColor: NSColor = .textBackgroundColor { didSet { needsDisplay = true } }
    /// Line numbers, and the caret's line, in the app's theme.
    public var numberColor: NSColor = .tertiaryLabelColor { didSet { needsDisplay = true } }
    public var currentNumberColor: NSColor = .labelColor { didSet { needsDisplay = true } }

    /// Empty space at the left, before the git markers. The app sets it so
    /// they start where its window's inset lines do, with the numbers a few
    /// points further in.
    public var leadingInset: CGFloat = 0 {
        didSet {
            guard leadingInset != oldValue else { return }
            needsDisplay = true
            // The editor sizes the gutter and places the text beside it.
            superview?.needsLayout = true
        }
    }

    private static let markerWidth: CGFloat = 4
    /// Space between the git markers and the widest line number.
    private static let markerGap: CGFloat = 4
    /// Space after the numbers.
    private static let padding: CGFloat = 8
    /// Extra room between the numbers and the text, so the first column
    /// doesn't read as part of the line number.
    private static let textGap: CGFloat = 8

    override public var isFlipped: Bool { true }

    override public init(frame: NSRect) {
        super.init(frame: frame)
        // Since macOS 14 views don't clip by default, and `draw` may be
        // handed a dirty rect reaching past the gutter. Unclipped, its
        // background fill covered the text beside it and the window's
        // other panes.
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Wide enough for the largest line number, and for two digits at least.
    var requiredWidth: CGFloat {
        let digits = max(2, String(lineIndex.lineCount).count)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        return ceil(leadingInset + Self.markerWidth + Self.markerGap + CGFloat(digits) * digitWidth
                    + Self.padding + Self.textGap)
    }

    override public func draw(_ dirtyRect: NSRect) {
        backgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        guard let textView else { return }
        let visible = textView.visibleRect
        if let band = textView.currentLineBand() {
            textView.currentLineColor.setFill()
            NSRect(x: 0, y: band.minY - visible.minY, width: bounds.width, height: band.height).fill()
        }
        guard let layout = textView.textLayoutManager,
              let storage = layout.textContentManager as? NSTextContentStorage else { return }

        let origin = textView.textContainerOrigin
        // Gutter y = text view y - visible.minY (both flipped, same height).
        let shift = origin.y - visible.minY
        let markersByLine = Dictionary(markers.map { ($0.line, $0) }, uniquingKeysWith: { first, _ in first })
        let problemsByLine = Dictionary(problemMarkers.map { ($0.line, $0) }, uniquingKeysWith: { first, _ in first })
        let problemFont = NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .bold)
        let length = (textView.textStorage?.length) ?? 0

        func drawNumber(_ line: Int, top: CGFloat, height: CGFloat) {
            let isCurrent = line == currentLine
            let problem = problemsByLine[line]
            let attributes: [NSAttributedString.Key: Any] = [
                .font: problem == nil ? font : problemFont,
                .foregroundColor: problem?.color ?? (isCurrent ? currentNumberColor : numberColor),
            ]
            let label = String(line + 1) as NSString
            let size = label.size(withAttributes: attributes)
            let y = top + shift + (height - size.height) / 2
            label.draw(at: NSPoint(x: bounds.width - Self.padding - Self.textGap - size.width, y: y), withAttributes: attributes)
            if let marker = markersByLine[line] {
                marker.color.setFill()
                NSBezierPath(roundedRect: NSRect(x: leadingInset, y: top + shift + 1,
                                                 width: Self.markerWidth, height: height - 2),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
        }

        if length == 0 {
            drawNumber(0, top: 0, height: font.boundingRectForFont.height + 4)
            return
        }

        let top = CGPoint(x: 0, y: max(0, visible.minY - origin.y))
        let start = layout.textLayoutFragment(for: top)?.rangeInElement.location ?? layout.documentRange.location
        let text = textView.textStorage?.string as NSString?
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.minY + origin.y > visible.maxY { return false }
            let offset = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
            let line = lineIndex.line(containing: offset)
            let lines = fragment.textLineFragments
            if let first = lines.first {
                drawNumber(line, top: frame.minY + first.typographicBounds.minY, height: first.typographicBounds.height)
            }
            // The empty line after a final newline lives in the last
            // fragment as an extra line fragment.
            if lines.count > 1, let extra = lines.last, extra.characterRange.length == 0,
               let text, NSMaxRange(fragment.rangeInElement.nsRange(in: storage)) >= text.length {
                drawNumber(line + 1, top: frame.minY + extra.typographicBounds.minY, height: extra.typographicBounds.height)
            }
            return true
        }
    }

    // MARK: Tooltips and clicks

    /// A click selects the line, like clicking a line number in Xcode.
    override public func mouseDown(with event: NSEvent) {
        guard let textView, let line = line(at: convert(event.locationInWindow, from: nil)) else { return }
        let start = lineIndex.start(ofLine: line)
        let end = line + 1 < lineIndex.lineCount ? lineIndex.start(ofLine: line + 1) : (textView.textStorage?.length ?? start)
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: start, length: end - start))
    }

    /// The 0-based line at a point in the gutter.
    private func line(at point: NSPoint) -> Int? {
        guard let textView, let layout = textView.textLayoutManager,
              let storage = layout.textContentManager as? NSTextContentStorage else { return nil }
        let y = point.y + textView.visibleRect.minY - textView.textContainerOrigin.y
        guard let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: y)) else { return lineIndex.lineCount - 1 }
        let offset = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
        return lineIndex.line(containing: offset)
    }
}

extension NSTextRange {
    /// The range as UTF-16 offsets in `storage`.
    func nsRange(in storage: NSTextContentStorage) -> NSRange {
        let start = storage.offset(from: storage.documentRange.location, to: location)
        let length = storage.offset(from: location, to: endLocation)
        return NSRange(location: start, length: length)
    }
}
