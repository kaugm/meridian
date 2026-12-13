import AppKit

/// What `CodeEditorView` reports to its owner (the app's buffer).
@MainActor
public protocol CodeEditorViewDelegate: AnyObject {
    /// The user changed the text (not `setText`).
    func editorTextDidChange(_ editor: CodeEditorView)
    func editorSelectionDidChange(_ editor: CodeEditorView)
    /// The undo stack for this editor's text. Each buffer has its own, so
    /// undo in one tab never reaches another.
    func editorUndoManager(_ editor: CodeEditorView) -> UndoManager?
}

/// The whole editor: a `CodeTextView` in a scroll view with the line-number
/// gutter beside it.
///
/// One instance lives per open buffer, kept while the tab is open, so
/// switching tabs keeps selection, scroll position and undo. The app's
/// representable puts the selected buffer's view on screen.
public final class CodeEditorView: NSView, NSTextViewDelegate, @MainActor NSTextStorageDelegate {
    public let textView: CodeTextView
    public let scrollView: NSScrollView
    public let gutter = LineNumberGutter()
    public weak var delegate: (any CodeEditorViewDelegate)?

    public private(set) var configuration: EditorConfiguration
    /// Line starts of the current text.
    public var lineIndex: LineIndex { gutter.lineIndex }
    /// True while `setText` replaces everything, so it isn't reported as an edit.
    private var replacingText = false
    /// The longest line in characters, for the view's width without wrapping.
    /// It only grows between full recounts; too wide is harmless.
    private var longestLine = 0
    /// The widest the view gets without wrapping; longer lines wrap.
    private static let maximumWidth: CGFloat = 1_000_000

    public init(configuration: EditorConfiguration) {
        self.configuration = configuration
        textView = CodeTextView.make()
        scrollView = NSScrollView()
        super.init(frame: .zero)

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        addSubview(scrollView)
        addSubview(gutter)

        textView.delegate = self
        textView.textStorage?.delegate = self
        gutter.textView = textView
        NotificationCenter.default.addObserver(self, selector: #selector(viewMoved(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(viewMoved(_:)),
                                               name: NSView.frameDidChangeNotification, object: textView)
        apply(configuration, previous: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Text

    /// The current text.
    public var text: String { textView.string }

    /// Replaces all text without an undo step (loading, reloading, reverting)
    /// and clears this buffer's undo history, which no longer applies.
    public func setText(_ text: String) {
        replacingText = true
        defer { replacingText = false }
        let attributed = NSAttributedString(string: text, attributes: textAttributes)
        textView.textStorage?.setAttributedString(attributed)
        recountLongestLine()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        delegate?.editorUndoManager(self)?.removeAllActions()
        selectionChanged()
    }

    /// Replaces all text as one undoable edit, keeping the caret near where
    /// it was (reloading a clean buffer from disk keeps undo working).
    public func replaceAllText(with text: String) {
        guard let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let full = NSRange(location: 0, length: storage.length)
        guard textView.shouldChangeText(in: full, replacementString: text) else { return }
        replacingText = true
        storage.replaceCharacters(in: full, with: NSAttributedString(string: text, attributes: textAttributes))
        textView.didChangeText()
        replacingText = false
        recountLongestLine()
        let caret = min(selection.location, storage.length)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        selectionChanged()
    }

    // MARK: Position

    /// The caret's 1-based line and column (UTF-16 units), and the length
    /// of the selection.
    public var cursor: (line: Int, column: Int, selectionLength: Int) {
        let selection = textView.selectedRange()
        let line = lineIndex.line(containing: selection.location)
        return (line + 1, selection.location - lineIndex.start(ofLine: line) + 1, selection.length)
    }

    /// Go › Go to Line: puts the caret on 1-based `line` (and `column`),
    /// centered in the view.
    public func goTo(line: Int, column: Int = 1) {
        let length = textView.textStorage?.length ?? 0
        let lineIndex = max(0, min(line - 1, self.lineIndex.lineCount - 1))
        let start = self.lineIndex.start(ofLine: lineIndex)
        let end = lineIndex + 1 < self.lineIndex.lineCount ? self.lineIndex.start(ofLine: lineIndex + 1) - 1 : length
        let location = min(start + max(column - 1, 0), max(start, end))
        let range = NSRange(location: location, length: 0)
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: NSRange(location: start, length: max(0, end - start)))
    }

    /// Puts keyboard focus in the text.
    public func focus() {
        window?.makeFirstResponder(textView)
    }

    // MARK: Configuration

    /// Applies new settings (font, tabs, wrapping, gutter, highlight).
    public func update(_ configuration: EditorConfiguration) {
        guard configuration != self.configuration else { return }
        let previous = self.configuration
        self.configuration = configuration
        apply(configuration, previous: previous)
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        [.font: configuration.font, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraphStyle]
    }

    private var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let space = (" " as NSString).size(withAttributes: [.font: configuration.font]).width
        style.tabStops = []
        style.defaultTabInterval = space * CGFloat(configuration.tabWidth)
        return style
    }

    private func apply(_ configuration: EditorConfiguration, previous: EditorConfiguration?) {
        textView.configuration = configuration
        if previous?.font != configuration.font || previous?.tabWidth != configuration.tabWidth {
            textView.font = configuration.font
            textView.defaultParagraphStyle = paragraphStyle
            textView.typingAttributes = textAttributes
            if let storage = textView.textStorage, storage.length > 0 {
                storage.addAttributes([.font: configuration.font, .paragraphStyle: paragraphStyle],
                                      range: NSRange(location: 0, length: storage.length))
            }
            gutter.font = .monospacedDigitSystemFont(ofSize: max(9, configuration.font.pointSize - 1), weight: .regular)
        }
        if previous?.wrapsLines != configuration.wrapsLines { applyWrapping(configuration.wrapsLines) }
        gutter.isHidden = !configuration.showsLineNumbers
        needsLayout = true
    }

    /// The text container always tracks the view's width; turning wrapping
    /// off makes the view as wide as the longest line instead. The usual
    /// recipe (a container that doesn't track, a horizontally resizable
    /// view) makes TextKit 2 lay out the whole document on every change:
    /// 4 s to open a 5 MB file and 450 ms per keystroke, measured.
    private func applyWrapping(_ wraps: Bool) {
        let huge = CGFloat.greatestFiniteMagnitude
        scrollView.hasHorizontalScroller = !wraps
        textView.isHorizontallyResizable = false
        textView.maxSize = NSSize(width: huge, height: huge)
        textView.textContainer?.widthTracksTextView = true
        updateTextWidth()
    }

    /// The text view's width: the visible width when wrapping, otherwise
    /// enough for the longest line (estimated from character counts in the
    /// monospaced font, with room for tabs and wide characters).
    private func updateTextWidth() {
        var width = scrollView.contentSize.width
        if !configuration.wrapsLines {
            let character = (" " as NSString).size(withAttributes: [.font: configuration.font]).width
            let needed = CGFloat(longestLine) * character * 1.1 + CGFloat(configuration.tabWidth * 8) * character
                + textView.textContainerInset.width * 2
            width = min(max(width, ceil(needed)), Self.maximumWidth)
        }
        if abs(textView.frame.width - width) > 0.5 {
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
        }
    }

    private func recountLongestLine() {
        longestLine = lineIndex.longestLine(textLength: textView.textStorage?.length ?? 0)
        updateTextWidth()
    }

    // MARK: Layout

    override public func layout() {
        super.layout()
        let width = gutter.isHidden ? 0 : gutter.requiredWidth
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scrollView.frame = NSRect(x: width, y: 0, width: max(0, bounds.width - width), height: bounds.height)
        updateTextWidth()
    }

    @objc private func viewMoved(_ notification: Notification) {
        gutter.needsDisplay = true
    }

    // MARK: NSTextStorageDelegate

    public func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                            range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        let before = gutter.requiredWidth
        gutter.lineIndex.update(editedRange: editedRange, delta: delta, in: textStorage.string as NSString)
        gutter.needsDisplay = true
        if gutter.requiredWidth != before { needsLayout = true }
        if !configuration.wrapsLines, !replacingText {
            let first = lineIndex.line(containing: editedRange.location)
            let last = lineIndex.line(containing: NSMaxRange(editedRange))
            let edited = lineIndex.longestLine(from: first, through: last, textLength: textStorage.length)
            if edited > longestLine {
                longestLine = edited
                needsLayout = true
            }
        }
        // Reported from here rather than `textDidChange`, which undo and
        // redo don't send.
        if !replacingText {
            delegate?.editorTextDidChange(self)
        }
    }

    // MARK: NSTextViewDelegate

    public func textViewDidChangeSelection(_ notification: Notification) {
        selectionChanged()
    }

    private func selectionChanged() {
        gutter.currentLine = lineIndex.line(containing: textView.selectedRange().location)
        delegate?.editorSelectionDidChange(self)
    }

    public func undoManager(for view: NSTextView) -> UndoManager? {
        delegate?.editorUndoManager(self)
    }
}
