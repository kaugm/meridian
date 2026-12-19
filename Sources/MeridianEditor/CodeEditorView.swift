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
    /// Items the app adds at the end of the text's context menu (Show File
    /// History), since the editor knows nothing of git.
    func editorContextMenuItems(_ editor: CodeEditorView) -> [NSMenuItem]
}

public extension CodeEditorViewDelegate {
    func editorContextMenuItems(_ editor: CodeEditorView) -> [NSMenuItem] { [] }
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
    /// Syntax colours, if the text's language has any. Setting it colours
    /// the current text.
    public var coloring: (any TextColoring)? {
        didSet {
            guard coloring !== oldValue else { return }
            oldValue?.invalidate = nil
            coloring?.invalidate = { [weak self] range in self?.invalidateColors(in: range) }
            if let storage = textView.textStorage { coloring?.textDidReset(storage.mutableString) }
            invalidateColors(in: nil)
        }
    }
    /// Line starts of the current text.
    public var lineIndex: LineIndex { gutter.lineIndex }
    /// True while `setText` replaces everything, so it isn't reported as an edit.
    private var replacingText = false
    /// True inside `didProcessEditing`, when the text storage has the new
    /// text but TextKit 2's content storage and layout still describe the
    /// old. Walking layout fragments then makes TextKit throw an
    /// Objective-C exception once the text got shorter (Minify, a reload
    /// with less text). AppKit catches it, but only after it has unwound
    /// through Swift frames, which leaves the concurrency runtime pointing
    /// at a dead stack frame and crashes the app moments later. So
    /// recolouring asked for meanwhile waits for the edit to finish.
    private var processingEdit = false
    /// Recolouring deferred by `processingEdit`: `.some(nil)` is all text.
    private var pendingColors: NSRange??
    /// The longest line in characters, for the view's width without wrapping.
    /// It only grows between full recounts; too wide is harmless.
    private var longestLine = 0
    /// The widest the view gets without wrapping; longer lines wrap.
    private static let maximumWidth: CGFloat = 1_000_000
    /// The text container's inset without a header, as `CodeTextView` sets it.
    private let baseInset: NSSize

    public init(configuration: EditorConfiguration) {
        self.configuration = configuration
        textView = CodeTextView.make()
        baseInset = textView.textContainerInset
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
        textView.gutter = gutter
        // TextKit asks for a fragment's rendering attributes just before
        // drawing it, so only visible lines are ever coloured.
        textView.textLayoutManager?.renderingAttributesValidator = { [weak self] manager, fragment in
            MainActor.assumeIsolated { self?.applyColors(to: fragment, in: manager) }
        }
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

    /// Replaces all text as one undoable edit named `actionName`, then puts
    /// the caret at `caret` (a UTF-16 offset in the new text) and scrolls
    /// to it: Format Document, Minify, Re-indent and the search's Replace.
    /// Unlike a reload, this is the user's edit, so the delegate hears of
    /// it and the buffer turns dirty.
    public func replaceAllText(with text: String, caret: Int, actionName: String) {
        replaceAllText(with: text)
        delegate?.editorTextDidChange(self)
        delegate?.editorUndoManager(self)?.setActionName(actionName)
        let location = min(max(caret, 0), textView.textStorage?.length ?? 0)
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
        selectionChanged()
    }

    // MARK: Problems

    /// One problem to show: a coloured line number in the gutter and a
    /// squiggle under its text. Lines and columns are 1-based, columns
    /// and lengths in UTF-16 units, as `Diagnostic` has them.
    public struct Problem: Equatable {
        public var line: Int
        public var column: Int
        public var length: Int
        public var color: NSColor
        public var message: String

        public init(line: Int, column: Int, length: Int, color: NSColor, message: String) {
            self.line = line
            self.column = column
            self.length = length
            self.color = color
            self.message = message
        }
    }

    /// The problems shown in this editor. Their positions are taken against
    /// the text as it is when they are set; the app sets them again after
    /// each check.
    public var problems: [Problem] = [] {
        didSet {
            guard problems != oldValue else { return }
            gutter.problemMarkers = problems.map {
                GutterMarker(line: max(0, $0.line - 1), color: $0.color, help: $0.message)
            }
            textView.underlines = problems.map {
                TextUnderline(range: range(line: $0.line, column: $0.column, length: $0.length), color: $0.color)
            }
        }
    }

    /// The text range of a 1-based line and column (UTF-16), clamped to the
    /// line and the text.
    public func range(line: Int, column: Int, length: Int) -> NSRange {
        let total = textView.textStorage?.length ?? 0
        let index = max(0, min(line - 1, lineIndex.lineCount - 1))
        let start = lineIndex.start(ofLine: index)
        let end = index + 1 < lineIndex.lineCount ? lineIndex.start(ofLine: index + 1) - 1 : total
        let location = min(start + max(column - 1, 0), max(start, end))
        return NSRange(location: location, length: max(0, min(length, total - location)))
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

    // MARK: Header

    /// A view above the first line that scrolls with the text, as if it
    /// were part of the document: the app's file path.
    ///
    /// It is a subview of the text view, at the top of the document and
    /// lined up with the code's first column, and the text container's
    /// top inset grows by its height so the first line starts below it,
    /// plus a blank line's space, in which the header is centred.
    /// The gutter places its numbers from the container's origin, so they
    /// move down with the text. Its height is its `fittingSize`, taken on
    /// each layout (a font change changes it).
    public var headerView: NSView? {
        didSet {
            guard headerView !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let headerView { textView.addSubview(headerView) }
            layoutHeader()
        }
    }

    /// The height of one line of code, left empty above the first line and
    /// below the last as if a hidden line were there. It is part of the
    /// document, so it scrolls away with the text.
    private var blankLineHeight: CGFloat {
        let font = configuration.font
        return ceil(font.ascender - font.descender + font.leading)
    }

    /// Sizes and places `headerView` and makes room above the text for it
    /// and a blank line, with the header centred in it. The text view has one inset for both ends, so the
    /// same room is left below the last line.
    private func layoutHeader() {
        let height = headerView.map { ceil($0.fittingSize.height) } ?? 0
        let inset = NSSize(width: baseInset.width, height: baseInset.height + height + blankLineHeight)
        if textView.textContainerInset != inset {
            textView.textContainerInset = inset
            gutter.needsDisplay = true
        }
        guard let headerView else { return }
        let x = inset.width + (textView.textContainer?.lineFragmentPadding ?? 0)
        // Centred between the top of the document and the first line.
        let y = ((inset.height - height) / 2).rounded()
        let frame = NSRect(x: x, y: y, width: max(0, scrollView.contentSize.width - x), height: height)
        if headerView.frame != frame { headerView.frame = frame }
    }

    // MARK: Configuration

    /// Applies new settings (font, tabs, wrapping, gutter, highlight).
    public func update(_ configuration: EditorConfiguration) {
        guard configuration != self.configuration else { return }
        let previous = self.configuration
        self.configuration = configuration
        apply(configuration, previous: previous)
    }

    /// The colour of text that has no syntax colour; the app sets its
    /// theme's. Changing it recolours the whole text.
    public var textColor: NSColor = .textColor {
        didSet {
            guard textColor != oldValue else { return }
            textView.typingAttributes[.foregroundColor] = textColor
            if let storage = textView.textStorage, storage.length > 0 {
                storage.addAttribute(.foregroundColor, value: textColor,
                                     range: NSRange(location: 0, length: storage.length))
            }
        }
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        [.font: configuration.font, .foregroundColor: textColor, .paragraphStyle: paragraphStyle]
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
    /// While wrapping, a sideways trackpad swipe mustn't nudge the text
    /// either, so horizontal elasticity is off.
    private func applyWrapping(_ wraps: Bool) {
        let huge = CGFloat.greatestFiniteMagnitude
        scrollView.hasHorizontalScroller = !wraps
        scrollView.horizontalScrollElasticity = wraps ? .none : .automatic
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
        layoutHeader()
    }

    @objc private func viewMoved(_ notification: Notification) {
        gutter.needsDisplay = true
    }

    // MARK: Colors

    /// Puts the colouring's colours on one layout fragment as rendering
    /// attributes, replacing what it had.
    private func applyColors(to fragment: NSTextLayoutFragment, in manager: NSTextLayoutManager) {
        guard let coloring, let range = nsRange(fragment.rangeInElement) else { return }
        manager.removeRenderingAttribute(.foregroundColor, for: fragment.rangeInElement)
        for run in coloring.colors(in: range) {
            guard let textRange = textRange(run.range) else { continue }
            manager.addRenderingAttribute(.foregroundColor, value: run.color, for: textRange)
        }
    }

    /// Marks colours stale so TextKit asks again when it next draws them.
    ///
    /// Lines already on screen aren't asked again: NSTextView draws each
    /// laid-out line into a cached subview. So the visible lines in the
    /// range are recoloured here and those subviews redrawn: a few dozen
    /// lines, whatever the file's size. This matters when colours arrive
    /// after the text is shown (a large file parsed in the background) and
    /// when an edit recolours lines below it (an opened quote, say).
    private func invalidateColors(in range: NSRange?) {
        if processingEdit {
            deferColors(in: range)
            return
        }
        guard let manager = textView.textLayoutManager, let content = textView.textContentStorage else { return }
        let length = content.textStorage?.length ?? 0
        let target = range.map { NSIntersectionRange($0, NSRange(location: 0, length: length)) }
            ?? NSRange(location: 0, length: length)
        manager.invalidateRenderingAttributes(for: textRange(target) ?? content.documentRange)
        guard let viewport = manager.textViewportLayoutController.viewportRange,
              let visible = nsRange(viewport) else { return }
        let overlap = NSIntersectionRange(visible, target)
        guard overlap.length > 0 || (target.length == 0 && NSLocationInRange(target.location, visible)) else { return }
        manager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard let fragmentRange = nsRange(fragment.rangeInElement),
                  fragmentRange.location < NSMaxRange(visible) else { return false }
            if NSIntersectionRange(fragmentRange, target).length > 0 { applyColors(to: fragment, in: manager) }
            return true
        }
        Self.redraw(textView)
    }

    /// Remembers a recolouring asked for during an edit, merged with any
    /// already waiting, and runs it once the edit has finished: on the
    /// main queue's next turn, after TextKit has caught up.
    private func deferColors(in range: NSRange?) {
        let first = pendingColors == nil
        switch (pendingColors, range) {
        case (nil, _): pendingColors = .some(range)
        case (.some(nil), _), (_, nil): pendingColors = .some(nil)
        case (.some(.some(let waiting)), .some(let range)): pendingColors = .some(NSUnionRange(waiting, range))
        }
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let pending = pendingColors else { return }
            pendingColors = nil
            invalidateColors(in: pending)
        }
    }

    /// Marks a view and everything inside it for drawing: the line
    /// subviews NSTextView keeps are private, so they're reached this way.
    private static func redraw(_ view: NSView) {
        view.needsDisplay = true
        for subview in view.subviews { redraw(subview) }
    }

    private func nsRange(_ range: NSTextRange) -> NSRange? {
        guard let content = textView.textContentStorage else { return nil }
        let start = content.offset(from: content.documentRange.location, to: range.location)
        let end = content.offset(from: content.documentRange.location, to: range.endLocation)
        return NSRange(location: start, length: max(0, end - start))
    }

    private func textRange(_ range: NSRange) -> NSTextRange? {
        guard let content = textView.textContentStorage,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    // MARK: NSTextStorageDelegate

    public func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                            range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        processingEdit = true
        defer { processingEdit = false }
        // Positions before the change come from the line index before it updates.
        let oldEnd = editedRange.location + editedRange.length - delta
        let start = position(of: editedRange.location)
        let oldEndPosition = position(of: oldEnd)
        let before = gutter.requiredWidth
        gutter.lineIndex.update(editedRange: editedRange, delta: delta, in: textStorage.string as NSString)
        if let coloring {
            if replacingText {
                coloring.textDidReset(textStorage.mutableString)
            } else {
                coloring.text(textStorage.mutableString, didChange: TextChange(
                    location: editedRange.location, oldLength: editedRange.length - delta,
                    newLength: editedRange.length, start: start, oldEnd: oldEndPosition,
                    newEnd: position(of: NSMaxRange(editedRange))))
            }
        }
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

    /// A text offset as a line and column, from the line index as it is now.
    private func position(of offset: Int) -> TextChange.Position {
        let line = lineIndex.line(containing: offset)
        return TextChange.Position(line: line, column: offset - lineIndex.start(ofLine: line))
    }

    // MARK: NSTextViewDelegate

    public func textViewDidChangeSelection(_ notification: Notification) {
        selectionChanged()
    }

    private func selectionChanged() {
        gutter.currentLine = lineIndex.line(containing: textView.selectedRange().location)
        delegate?.editorSelectionDidChange(self)
    }

    /// Appends the delegate's items to AppKit's own text menu.
    public func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        let items = delegate?.editorContextMenuItems(self) ?? []
        guard !items.isEmpty else { return menu }
        menu.addItem(.separator())
        items.forEach(menu.addItem)
        return menu
    }

    public func undoManager(for view: NSTextView) -> UndoManager? {
        delegate?.editorUndoManager(self)
    }
}
