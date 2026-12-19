import AppKit
import MeridianCore
import MeridianGit
import MeridianSyntax
import SwiftUI

// MARK: Colours

/// Git's colours and letters, shared by the Changes view, the Files tree's
/// badges, the diff view and the editor's gutter: ayu's version-control
/// colours (`gitDecoration.*`, `editorGutter.*`). Every state also has a
/// letter or sign, so none is told apart by colour alone.
enum GitStyle {
    static let added = Ayu.vcsAdded.color
    static let modified = Ayu.vcsModified.color
    static let removed = Ayu.vcsRemoved.color
    static let conflicted = Ayu.keyword.color

    static func color(for status: GitFileStatus) -> NSColor {
        switch status {
        case .added, .untracked, .copied: added
        case .modified, .renamed, .typeChanged: modified
        case .deleted: removed
        case .conflicted: conflicted
        case .ignored: .tertiaryLabelColor
        }
    }

    static func swiftUIColor(for status: GitFileStatus) -> Color {
        Color(nsColor: color(for: status))
    }

    /// The gutter marker colour for a changed line in the editor.
    static func color(for kind: GitLineChanges.Kind) -> NSColor {
        switch kind {
        case .added: added
        case .modified: modified
        case .deleted: removed
        }
    }
}

// MARK: - Rendering

/// A diff laid out as text for `DiffTextView`: one row per line with its
/// kind and line numbers, the word-level ranges to highlight, and where
/// each run of changes starts (for next/previous change). Unchanged
/// stretches between hunks fold into one "⋯ N unchanged lines" row.
struct DiffRendering {
    enum Kind: Equatable {
        case context
        case added
        case removed
        /// A removed line that an added line replaced (paired by `WordDiff`).
        case modifiedOld
        /// The added line that replaced a removed one.
        case modifiedNew
        /// Folded unchanged lines between hunks, with git's section name.
        case separator
        /// A note about the file (binary, mode change, rename, no newline).
        case notice
    }

    struct Row {
        let kind: Kind
        let old: Int?
        let new: Int?
        /// The row's characters in `text`, without the newline.
        let range: NSRange
    }

    let text: String
    let rows: [Row]
    /// Changed words, in `text`'s UTF-16 offsets, and the row kind they belong to.
    let words: [(range: NSRange, kind: Kind)]
    /// Rows that start a run of changes.
    let changeStarts: [Int]
    /// The widest line number, for the gutter.
    let maxNumber: Int

    init(file: GitDiff.File?) {
        var text = ""
        var offset = 0
        var rows: [Row] = []
        var words: [(NSRange, Kind)] = []
        var maxNumber = 1

        func add(_ line: String, _ kind: Kind, old: Int? = nil, new: Int? = nil) -> Int {
            if !rows.isEmpty {
                text += "\n"
                offset += 1
            }
            let length = line.utf16.count
            rows.append(Row(kind: kind, old: old, new: new, range: NSRange(location: offset, length: length)))
            text += line
            offset += length
            maxNumber = max(maxNumber, old ?? 0, new ?? 0)
            return rows.count - 1
        }

        guard let file else {
            _ = add("No changes.", .notice)
            self.init(text: text, rows: rows, words: [], changeStarts: [], maxNumber: maxNumber)
            return
        }
        if file.change == .renamed || file.change == .copied, let old = file.oldPath {
            let verb = file.change == .renamed ? "Renamed" : "Copied"
            _ = add("\(verb) from \(old)" + (file.similarity.map { " (\($0)% similar)" } ?? "") + ".", .notice)
        }
        if let old = file.oldMode, let new = file.newMode, old != new {
            _ = add("Mode changed from \(old) to \(new).", .notice)
        }
        if file.isBinary {
            _ = add("Binary file: there is no text to compare.", .notice)
        } else if file.hunks.isEmpty && rows.isEmpty {
            _ = add(file.change == .added ? "Empty file." : "No changes.", .notice)
        }

        var oldEnd = 1
        for hunk in file.hunks {
            let gap = hunk.oldStart - oldEnd
            if gap > 0 || !hunk.section.isEmpty {
                let folded = gap > 0 ? "⋯ \(gap) unchanged line\(gap == 1 ? "" : "s")" : "⋯"
                _ = add(folded + (hunk.section.isEmpty ? "" : "   " + hunk.section), .separator)
            }
            oldEnd = hunk.oldStart + hunk.oldCount
            let pairs = WordDiff.pairs(in: hunk.lines)
            var partner: [Int: Int] = [:]
            for pair in pairs {
                partner[pair.removed] = pair.added
                partner[pair.added] = pair.removed
            }
            var rowOf: [Int: Int] = [:]
            for (index, line) in hunk.lines.enumerated() {
                let kind: Kind = switch line.kind {
                case .context: .context
                case .added: partner[index] == nil ? .added : .modifiedNew
                case .removed: partner[index] == nil ? .removed : .modifiedOld
                }
                rowOf[index] = add(line.text, kind, old: line.oldNumber, new: line.newNumber)
                if line.missingNewline { _ = add("↵ No newline at end of file", .notice) }
            }
            for pair in pairs {
                guard let removedRow = rowOf[pair.removed], let addedRow = rowOf[pair.added] else { continue }
                let result = WordDiff.compare(hunk.lines[pair.removed].text, hunk.lines[pair.added].text)
                // A line changed throughout gains nothing from word highlights.
                if result.removed.count + result.added.count > 6 { continue }
                for range in result.removed {
                    words.append((NSRange(location: rows[removedRow].range.location + range.location,
                                          length: range.length), .modifiedOld))
                }
                for range in result.added {
                    words.append((NSRange(location: rows[addedRow].range.location + range.location,
                                          length: range.length), .modifiedNew))
                }
            }
        }

        var starts: [Int] = []
        var previousChanged = false
        for (index, row) in rows.enumerated() {
            let changed = [.added, .removed, .modifiedOld, .modifiedNew].contains(row.kind)
            if changed && !previousChanged { starts.append(index) }
            previousChanged = changed
        }
        self.init(text: text, rows: rows, words: words, changeStarts: starts, maxNumber: maxNumber)
    }

    private init(text: String, rows: [Row], words: [(range: NSRange, kind: Kind)], changeStarts: [Int], maxNumber: Int) {
        self.text = text
        self.rows = rows
        self.words = words
        self.changeStarts = changeStarts
        self.maxNumber = maxNumber
    }

    /// The row holding UTF-16 offset `offset`.
    func row(at offset: Int) -> Int {
        var low = 0
        var high = rows.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if rows[middle].range.location <= offset { low = middle } else { high = middle - 1 }
        }
        return max(0, low)
    }
}

// MARK: - Text view

/// The read-only TextKit 2 view behind the diff: the diff's text with
/// syntax colours and word highlights, and, drawn behind it, each row's
/// wash across the full width and a gutter with the old and new line
/// numbers and a sign (+ added, − removed, ~ modified). Drawing the gutter
/// in the view itself keeps it in step with the text as it scrolls.
final class DiffTextView: NSTextView {
    var rendering: DiffRendering?
    var font_: NSFont = .monospacedSystemFont(ofSize: 12, weight: .regular)

    /// Width of one line number column.
    private var numberWidth: CGFloat = 30
    static let signWidth: CGFloat = 14
    static let barWidth: CGFloat = 3

    /// Empty space at the left, before the change bars, so they start where
    /// the window's inset lines do, as the editor's do (ADR 0042). The rows'
    /// washes still start at the edge.
    var leadingInset: CGFloat = 0 {
        didSet {
            guard leadingInset != oldValue else { return }
            textContainer?.lineFragmentPadding = gutterWidth
            needsDisplay = true
        }
    }

    var gutterWidth: CGFloat { leadingInset + 2 * numberWidth + Self.signWidth + 10 }

    /// Builds a TextKit 2 text view; asking an NSTextView for its
    /// `layoutManager` would switch it to TextKit 1 (CLAUDE.md).
    static func make() -> DiffTextView {
        let view = DiffTextView(usingTextLayoutManager: true)
        precondition(view.textLayoutManager != nil, "DiffTextView must be built on TextKit 2")
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = true
        view.backgroundColor = PaneStyle.backgroundColor
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.autoresizingMask = [.width]
        return view
    }

    /// Shows `rendering` in `font`, coloured for `language`.
    func show(_ rendering: DiffRendering, font: NSFont, language: SyntaxLanguage?) {
        self.rendering = rendering
        font_ = font
        let digits = max(3, String(rendering.maxNumber).count)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: Self.numberFont(font)]).width
        numberWidth = CGFloat(digits) * digitWidth + 8
        textContainerInset = NSSize(width: 0, height: 6)
        textContainer?.lineFragmentPadding = gutterWidth

        let attributed = NSMutableAttributedString(string: rendering.text, attributes: [
            .font: font, .foregroundColor: PaneStyle.textColor,
        ])
        let whole = NSRange(location: 0, length: attributed.length)
        if let language, whole.length > 0, whole.length < 2_000_000 {
            let highlighter = SyntaxHighlighter(language: language)
            highlighter.setText(rendering.text as NSString)
            for highlight in highlighter.highlights(in: whole) {
                if let color = SyntaxTheme.color(for: highlight.role) {
                    attributed.addAttribute(.foregroundColor, value: color, range: highlight.range)
                }
            }
        }
        for row in rendering.rows where row.kind == .separator || row.kind == .notice {
            attributed.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                      .font: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)],
                                     range: row.range)
        }
        for word in rendering.words {
            let color = word.kind == .modifiedOld ? GitStyle.removed : GitStyle.added
            attributed.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.32), range: word.range)
        }
        textStorage?.setAttributedString(attributed)
        needsDisplay = true
    }

    private static func numberFont(_ font: NSFont) -> NSFont {
        .monospacedDigitSystemFont(ofSize: max(9, font.pointSize - 1), weight: .regular)
    }

    // MARK: Drawing

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let rendering, let layout = textLayoutManager,
              let storage = layout.textContentManager as? NSTextContentStorage else { return }
        let origin = textContainerOrigin
        let numberFont = Self.numberFont(font_)
        let numberColor = PaneStyle.lineNumberColor
        // Read here: the nested `draw` below isn't on the main actor.
        let leadingInset = leadingInset
        let top = CGPoint(x: 0, y: max(0, rect.minY - origin.y))
        let start = layout.textLayoutFragment(for: top)?.rangeInElement.location ?? layout.documentRange.location

        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: 0, dy: origin.y)
            if frame.minY > rect.maxY { return false }
            let offset = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
            let row = rendering.rows[rendering.row(at: offset)]
            let band = NSRect(x: 0, y: frame.minY, width: bounds.width, height: frame.height)

            if let wash = Self.wash(for: row.kind) {
                wash.setFill()
                band.fill()
            }
            if let bar = Self.bar(for: row.kind) {
                bar.setFill()
                NSRect(x: leadingInset, y: frame.minY, width: Self.barWidth, height: frame.height).fill()
            }
            let lineHeight = fragment.textLineFragments.first?.typographicBounds.height ?? frame.height
            let attributes: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: numberColor]
            func draw(_ string: String, right: CGFloat, color: NSColor? = nil) {
                var attributes = attributes
                if let color { attributes[.foregroundColor] = color }
                let size = (string as NSString).size(withAttributes: attributes)
                let y = frame.minY + (lineHeight - size.height) / 2
                (string as NSString).draw(at: NSPoint(x: leadingInset + right - size.width, y: y), withAttributes: attributes)
            }
            if let old = row.old { draw(String(old), right: numberWidth) }
            if let new = row.new { draw(String(new), right: 2 * numberWidth) }
            if let sign = Self.sign(for: row.kind) {
                draw(sign, right: 2 * numberWidth + Self.signWidth, color: Self.bar(for: row.kind))
            }
            return true
        }
    }

    /// The row's background across the full width.
    private static func wash(for kind: DiffRendering.Kind) -> NSColor? {
        switch kind {
        case .added, .modifiedNew: GitStyle.added.withAlphaComponent(0.12)
        case .removed, .modifiedOld: GitStyle.removed.withAlphaComponent(0.12)
        case .separator: NSColor.secondaryLabelColor.withAlphaComponent(0.06)
        case .context, .notice: nil
        }
    }

    /// The bar at the gutter's edge: blue for a modified pair, so a change
    /// within a line reads differently from a whole new or removed line.
    private static func bar(for kind: DiffRendering.Kind) -> NSColor? {
        switch kind {
        case .added: GitStyle.added
        case .removed: GitStyle.removed
        case .modifiedOld, .modifiedNew: GitStyle.modified
        case .context, .separator, .notice: nil
        }
    }

    private static func sign(for kind: DiffRendering.Kind) -> String? {
        switch kind {
        case .added: "+"
        case .removed: "−"
        case .modifiedOld, .modifiedNew: "~"
        case .context, .separator, .notice: nil
        }
    }

    // MARK: Navigation

    /// Scrolls to the next (+1) or previous (-1) run of changes after or
    /// before the caret, and puts the caret there.
    func step(_ direction: Int) {
        guard let rendering, !rendering.changeStarts.isEmpty else { return }
        let caret = selectedRange().location
        let current = rendering.row(at: caret)
        let target: Int? = direction > 0
            ? rendering.changeStarts.first { $0 > current } ?? rendering.changeStarts.first
            : rendering.changeStarts.last { $0 < current } ?? rendering.changeStarts.last
        guard let target else { return }
        let range = NSRange(location: rendering.rows[target].range.location, length: 0)
        setSelectedRange(range)
        scrollRangeToVisible(range)
        // Leave some context above the change.
        if let scroll = enclosingScrollView {
            let point = scroll.contentView.bounds.origin
            scroll.contentView.scroll(to: NSPoint(x: point.x, y: max(0, point.y - 60)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}

/// `DiffTextView` in a scroll view, for SwiftUI.
struct DiffTextRepresentable: NSViewRepresentable {
    let file: GitDiff.File?
    let font: NSFont
    /// Changes when the model asks to step, with the direction.
    let step: (id: Int, direction: Int)
    /// Space left of the change bars, the window's edge inset (ADR 0042).
    let leadingInset: CGFloat

    final class Coordinator {
        var file: GitDiff.File??
        var fontName = ""
        var step = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let text = DiffTextView.make()
        text.frame = NSRect(origin: .zero, size: scroll.contentSize)
        scroll.documentView = text
        context.coordinator.step = step.id
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? DiffTextView else { return }
        text.leadingInset = leadingInset
        let coordinator = context.coordinator
        let fontKey = font.fontName + "\(font.pointSize)"
        if coordinator.file != .some(file) || coordinator.fontName != fontKey {
            coordinator.file = .some(file)
            coordinator.fontName = fontKey
            let language = file.flatMap { SyntaxLanguage.detect(fileName: ($0.path as NSString).lastPathComponent) }
            text.show(DiffRendering(file: file), font: font, language: language)
        }
        if coordinator.step != step.id {
            coordinator.step = step.id
            text.step(step.direction)
        }
    }
}

// MARK: - Diff area

/// The diff in the editor area, in place of the selected tab: a header
/// with the file's name, the mode picker (Unstaged / Staged / vs HEAD) and
/// a close button, over the diff. Choosing a tab or opening a file closes it.
struct DiffArea: View {
    let model: GitDiffModel
    let git: GitStore
    let settings: AppSettings
    @Environment(\.editorInsets) private var insets

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: PaneStyle.divider).editorInset()
            content
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ModeGlyph.git.icon(size: 12).foregroundStyle(.secondary)
            Text(model.title)
                .font(PaneStyle.chromeFont(size: 12))
                .lineLimit(1)
            Text(model.path)
                .font(PaneStyle.chromeFont(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if model.hasModes {
                Picker("Compare", selection: Binding(get: { model.mode }, set: { model.mode = $0 })) {
                    ForEach(GitDiff.Mode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            } else if case .compare = model.source {
                Text("Disk ↔ Unsaved").font(.caption).foregroundStyle(.secondary)
            }
            Button { model.step(-1) } label: { Image(systemName: "chevron.up") }
                .help("Previous Change (⌥⌘↑)")
            Button { model.step(1) } label: { Image(systemName: "chevron.down") }
                .help("Next Change (⌥⌘↓)")
            Button { git.closeDiff() } label: { Image(systemName: "xmark") }
                .help("Close Diff")
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.borderless)
        .editorInset()
        .frame(height: 30)
    }

    @ViewBuilder private var content: some View {
        if let error = model.error {
            CommandFailureView(error: error) { Task { await model.reload() } }
                .padding(.vertical)
                .editorInset()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if model.isLoading && model.file == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            DiffTextRepresentable(file: model.file, font: settings.editorFont, step: model.stepRequest,
                                  leadingInset: insets.leading)
        }
    }
}
