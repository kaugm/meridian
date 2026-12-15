import AppKit
import os

/// How an editor looks and behaves; the app builds it from Settings and the
/// buffer (language, large-file mode).
public struct EditorConfiguration: Equatable {
    public var font: NSFont
    public var tabWidth: Int
    public var insertSpaces: Bool
    public var wrapsLines: Bool
    public var showsLineNumbers: Bool
    public var highlightsCurrentLine: Bool
    /// The language's line-comment token, for Toggle Comment; nil disables it.
    public var lineComment: String?

    public init(font: NSFont, tabWidth: Int = 2, insertSpaces: Bool = true, wrapsLines: Bool = false,
                showsLineNumbers: Bool = true, highlightsCurrentLine: Bool = true, lineComment: String? = nil) {
        self.font = font
        self.tabWidth = tabWidth
        self.insertSpaces = insertSpaces
        self.wrapsLines = wrapsLines
        self.showsLineNumbers = showsLineNumbers
        self.highlightsCurrentLine = highlightsCurrentLine
        self.lineComment = lineComment
    }

    /// One level of indentation.
    public var indentUnit: String { TextEditing.indentUnit(tabWidth: tabWidth, insertSpaces: insertSpaces) }
}

/// A stretch of text underlined with a squiggle, in a problem's colour.
public struct TextUnderline: Equatable {
    /// UTF-16 offsets; an empty range marks the character there.
    public var range: NSRange
    public var color: NSColor

    public init(range: NSRange, color: NSColor) {
        self.range = range
        self.color = color
    }
}

/// The editor's `NSTextView`, always on TextKit 2 (ADR 0002).
///
/// Everything a plain `NSTextView` gives for free stays: undo, the find
/// bar, input methods, Services, spelling-free typing and the standard key
/// bindings. On top it adds code editing: auto-indent on Return, soft tabs,
/// indent/outdent and Toggle Comment as responder-chain actions (so menu
/// items reach whichever editor has focus), and a current-line highlight.
///
/// TextKit 2 is easy to lose: asking any `NSTextView` for `layoutManager`
/// silently rebuilds it on TextKit 1. This class never does, and it watches
/// for the switch: in debug builds a fallback stops at an assertion.
public final class CodeTextView: NSTextView {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "editor")

    /// Set by `CodeEditorView`.
    var configuration: EditorConfiguration? {
        didSet { if configuration?.highlightsCurrentLine != oldValue?.highlightsCurrentLine { needsDisplay = true } }
    }

    /// False once AppKit has switched this view to TextKit 1. Checked by the
    /// tests and the benchmark; should never happen.
    public private(set) var isOnTextKit2 = true

    /// Builds a TextKit 2 text view set up for code.
    static func make() -> CodeTextView {
        let view = CodeTextView(usingTextLayoutManager: true)
        precondition(view.textLayoutManager != nil, "CodeTextView must be built on TextKit 2")
        view.configureForCode()
        NotificationCenter.default.addObserver(
            view, selector: #selector(willSwitchToTextKit1(_:)),
            name: NSTextView.willSwitchToNSLayoutManagerNotification, object: view)
        return view
    }

    private func configureForCode() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        usesFontPanel = false
        usesRuler = false
        usesInspectorBar = false
        smartInsertDeleteEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        // The switches above leave AppKit's text checker scheduled after
        // every edit (language detection and the like), reading the text
        // around the caret on the main thread; inline predictions and
        // Writing Tools do the same. Code needs none of it (Phase 13).
        enabledTextCheckingTypes = 0
        inlinePredictionType = .no
        writingToolsBehavior = .none
        displaysLinkToolTips = false
        textContainerInset = NSSize(width: 4, height: 6)
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        insertionPointColor = .textColor
        isVerticallyResizable = true
        autoresizingMask = [.width]
    }

    @objc private func willSwitchToTextKit1(_ notification: Notification) {
        isOnTextKit2 = false
        Self.log.fault("CodeTextView fell back to TextKit 1")
        assertionFailure("CodeTextView fell back to TextKit 1; something asked for layoutManager")
    }

    // MARK: Typing

    /// Return: newline plus indentation (see `TextEditing.newline`).
    override public func insertNewline(_ sender: Any?) {
        guard !hasMarkedText(), let configuration, let text = textStorage?.string as NSString? else {
            super.insertNewline(sender)
            return
        }
        let selection = selectedRange()
        let (inserted, caretOffset) = TextEditing.newline(text, caret: selection.location, unit: configuration.indentUnit)
        insertText(inserted, replacementRange: selection)
        setSelectedRange(NSRange(location: selection.location + caretOffset, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    /// Tab: spaces to the next tab stop (or a tab); with several lines
    /// selected, indents them.
    override public func insertTab(_ sender: Any?) {
        guard !hasMarkedText(), let configuration, let text = textStorage?.string as NSString? else {
            super.insertTab(sender)
            return
        }
        let selection = selectedRange()
        if selection.length > 0, text.substring(with: selection).contains("\n") {
            indentLines(sender)
            return
        }
        insertText(TextEditing.tab(text, caret: selection.location, tabWidth: configuration.tabWidth,
                                   insertSpaces: configuration.insertSpaces),
                   replacementRange: selection)
    }

    /// Shift-Tab: outdents the selected lines.
    override public func insertBacktab(_ sender: Any?) {
        outdentLines(sender)
    }

    // MARK: Commands

    /// Edit › Shift Right (Command-]).
    @objc public func indentLines(_ sender: Any?) {
        guard let configuration, let text = textStorage?.string as NSString? else { return }
        apply(TextEditing.indent(text, selection: selectedRange(), unit: configuration.indentUnit), name: "Shift Right")
    }

    /// Edit › Shift Left (Command-[).
    @objc public func outdentLines(_ sender: Any?) {
        guard let configuration, let text = textStorage?.string as NSString? else { return }
        apply(TextEditing.outdent(text, selection: selectedRange(), tabWidth: configuration.tabWidth), name: "Shift Left")
    }

    /// Edit › Toggle Comment (Command-/), with the language's line comment.
    @objc public func toggleLineComment(_ sender: Any?) {
        guard let token = configuration?.lineComment, let text = textStorage?.string as NSString? else {
            NSSound.beep()
            return
        }
        apply(TextEditing.toggleComment(text, selection: selectedRange(), token: token), name: "Toggle Comment")
    }

    /// Applies a command's change as one undoable edit.
    func apply(_ change: TextEditing.Change, name: String) {
        guard isEditable, let textStorage, shouldChangeText(in: change.range, replacementString: change.replacement) else { return }
        textStorage.replaceCharacters(in: change.range, with: change.replacement)
        didChangeText()
        undoManager?.setActionName(name)
        setSelectedRange(change.selection)
        scrollRangeToVisible(change.selection)
    }

    override public func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(toggleLineComment(_:)): isEditable && configuration?.lineComment != nil
        case #selector(indentLines(_:)), #selector(outdentLines(_:)): isEditable
        default: super.validateUserInterfaceItem(item)
        }
    }

    // MARK: Current line

    override public func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if configuration?.highlightsCurrentLine == true {
            setNeedsDisplay(visibleRect)
            gutter?.needsDisplay = true
        }
    }

    /// The gutter beside this view, which continues the current-line band
    /// to the editor's left edge (`LineNumberGutter`).
    weak var gutter: LineNumberGutter?

    /// The band behind the caret's line; the app sets its theme's colour.
    public var currentLineColor: NSColor = NSColor.labelColor.withAlphaComponent(0.06) {
        didSet { needsDisplay = true; gutter?.needsDisplay = true }
    }

    /// The current-line band in this view's coordinates, or nil when the
    /// highlight is off or the selection spans lines. The gutter draws the
    /// same band so the two meet.
    func currentLineBand() -> NSRect? {
        guard configuration?.highlightsCurrentLine == true else { return nil }
        return currentLineRect()
    }

    override public func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if let line = currentLineBand(), line.intersects(rect) {
            currentLineColor.setFill()
            line.fill()
        }
        drawUnderlines(in: rect)
    }

    // MARK: Underlines

    /// Problems to underline with a squiggle (Phase 08), set by
    /// `CodeEditorView.problems`. They are drawn with the background, under
    /// the text, and only where they are on screen.
    var underlines: [TextUnderline] = [] {
        didSet { if underlines != oldValue { needsDisplay = true } }
    }

    private func drawUnderlines(in rect: NSRect) {
        guard !underlines.isEmpty, let layout = textLayoutManager,
              let content = layout.textContentManager as? NSTextContentStorage,
              let string = textStorage?.string as NSString?,
              let viewport = layout.textViewportLayoutController.viewportRange else { return }
        let visible = viewport.nsRange(in: content)
        let origin = textContainerOrigin
        let area = rect.insetBy(dx: 0, dy: -4)
        for underline in underlines {
            let range = Self.drawableRange(underline.range, in: string)
            guard NSIntersectionRange(range, visible).length > 0 || NSLocationInRange(range.location, visible),
                  let start = content.location(content.documentRange.location, offsetBy: range.location),
                  let end = content.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { continue }
            underline.color.setStroke()
            layout.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                let segment = frame.offsetBy(dx: origin.x, dy: origin.y)
                if segment.intersects(area) {
                    Self.squiggle(from: segment.minX, to: max(segment.maxX, segment.minX + 6), y: segment.maxY - 1.5).stroke()
                }
                return true
            }
        }
    }

    /// A point problem underlines the character there, or the one before
    /// it at the end of a line.
    private static func drawableRange(_ range: NSRange, in string: NSString) -> NSRange {
        let length = string.length
        let location = min(max(range.location, 0), length)
        if range.length > 0 { return NSRange(location: location, length: min(range.length, length - location)) }
        if location < length, string.character(at: location) != 0x0A { return NSRange(location: location, length: 1) }
        if location > 0, string.character(at: location - 1) != 0x0A { return NSRange(location: location - 1, length: 1) }
        return NSRange(location: location, length: 0)
    }

    /// A wavy line, as spelling and compiler errors are drawn.
    private static func squiggle(from start: CGFloat, to end: CGFloat, y: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = 1
        let step: CGFloat = 2
        var x = start
        var up = true
        path.move(to: NSPoint(x: x, y: y))
        while x < end {
            x += step
            path.line(to: NSPoint(x: min(x, end), y: y + (up ? -1.5 : 0)))
            up.toggle()
        }
        return path
    }

    /// The full-width rect of the paragraph holding the caret, in view
    /// coordinates; nil with a multi-line selection.
    private func currentLineRect() -> NSRect? {
        let selection = selectedRange()
        guard let layout = textLayoutManager, let storage = layout.textContentManager as? NSTextContentStorage,
              let string = textStorage?.string as NSString?,
              selection.length == 0 || !string.substring(with: selection).contains("\n")
        else { return nil }
        let origin = textContainerOrigin
        guard let location = storage.location(storage.documentRange.location, offsetBy: selection.location),
              let fragment = layout.textLayoutFragment(for: location)
        else { return nil }
        var frame = fragment.layoutFragmentFrame
        // At the very end after a newline the caret sits on the fragment's
        // extra line; highlight that line only.
        if selection.location == string.length, string.hasSuffix("\n"),
           let extra = fragment.textLineFragments.last, fragment.textLineFragments.count > 1 {
            frame = NSRect(x: frame.minX, y: frame.minY + extra.typographicBounds.minY,
                           width: frame.width, height: extra.typographicBounds.height)
        }
        return NSRect(x: 0, y: frame.minY + origin.y, width: bounds.width, height: frame.height)
    }
}
