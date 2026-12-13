import Foundation

/// The editor's text commands as pure functions over the text and the
/// selection, so they are unit-tested without a text view.
///
/// Each returns a `Change`: one replacement of a whole-line block, which the
/// text view applies as a single undoable edit, plus the selection after it.
/// Offsets are UTF-16, like `NSString` and `NSTextView`.
public enum TextEditing {
    /// One replacement and the selection that follows it.
    public struct Change: Equatable, Sendable {
        public let range: NSRange
        public let replacement: String
        public let selection: NSRange
    }

    // MARK: Lines

    /// The whole lines a selection touches. A selection that ends right
    /// after a newline doesn't take in the next line (selecting lines by
    /// dragging down the gutter ends there).
    static func lineBlock(_ text: NSString, _ selection: NSRange) -> NSRange {
        var selection = selection
        if selection.length > 0, text.character(at: NSMaxRange(selection) - 1) == 0x0A {
            selection.length -= 1
        }
        return text.lineRange(for: selection)
    }

    /// The block's lines without terminators, and whether it ended in one.
    private static func lines(of block: String) -> ([String], Bool) {
        var lines = block.components(separatedBy: "\n")
        let trailing = block.hasSuffix("\n")
        if trailing { lines.removeLast() }
        return (lines, trailing)
    }

    private static func leadingWhitespace(_ line: String) -> Int {
        line.utf16.prefix { $0 == 0x20 || $0 == 0x09 }.count
    }

    private static func isBlank(_ line: String) -> Bool {
        leadingWhitespace(line) == line.utf16.count
    }

    /// Joins lines back and picks the selection: a caret moves by
    /// `caretShift`, a range selects the block.
    private static func change(_ block: NSRange, _ lines: [String], trailing: Bool,
                               selection: NSRange, caretShift: Int) -> Change {
        let replacement = lines.joined(separator: "\n") + (trailing ? "\n" : "")
        let length = replacement.utf16.count
        let newSelection = selection.length == 0
            ? NSRange(location: max(block.location, selection.location + caretShift), length: 0)
            : NSRange(location: block.location, length: length - (trailing ? 1 : 0))
        return Change(range: block, replacement: replacement, selection: newSelection)
    }

    // MARK: Commands

    /// Edit › Toggle Comment (Command-/): comments the selected lines with
    /// `token` at their common indentation, or uncomments them when every
    /// non-blank line already starts with it. Blank lines are left alone
    /// unless every line is blank.
    public static func toggleComment(_ text: NSString, selection: NSRange, token: String) -> Change {
        let block = lineBlock(text, selection)
        var (lines, trailing) = lines(of: text.substring(with: block))
        let caretColumn = selection.location - block.location
        let tokenLength = token.utf16.count
        let candidates = lines.indices.filter { !isBlank(lines[$0]) }
        let targets = candidates.isEmpty ? Array(lines.indices) : candidates
        let commented = !candidates.isEmpty && candidates.allSatisfy {
            let line = lines[$0]
            return line.utf16.dropFirst(leadingWhitespace(line)).starts(with: token.utf16)
        }
        var caretShift = 0
        if commented {
            for index in targets {
                let line = lines[index] as NSString
                let at = leadingWhitespace(lines[index])
                var removed = tokenLength
                if at + removed < line.length, line.character(at: at + removed) == 0x20 { removed += 1 }
                lines[index] = line.replacingCharacters(in: NSRange(location: at, length: removed), with: "")
                if index == 0, caretColumn > at { caretShift = -min(removed, caretColumn - at) }
            }
        } else {
            let column = targets.map { leadingWhitespace(lines[$0]) }.min() ?? 0
            let insertion = token + " "
            for index in targets {
                let line = lines[index] as NSString
                let at = min(column, line.length)
                lines[index] = line.replacingCharacters(in: NSRange(location: at, length: 0), with: insertion)
                if index == 0, caretColumn >= at { caretShift = insertion.utf16.count }
            }
        }
        return change(block, lines, trailing: trailing, selection: selection, caretShift: caretShift)
    }

    /// Edit › Shift Right (Command-]): adds `unit` (a tab or spaces) before
    /// each non-blank selected line.
    public static func indent(_ text: NSString, selection: NSRange, unit: String) -> Change {
        let block = lineBlock(text, selection)
        var (lines, trailing) = lines(of: text.substring(with: block))
        var caretShift = 0
        for index in lines.indices where !isBlank(lines[index]) {
            lines[index] = unit + lines[index]
            if index == 0 { caretShift = unit.utf16.count }
        }
        return change(block, lines, trailing: trailing, selection: selection, caretShift: caretShift)
    }

    /// Edit › Shift Left (Command-[): removes one level of indentation (a
    /// tab, or up to `tabWidth` spaces) from each selected line.
    public static func outdent(_ text: NSString, selection: NSRange, tabWidth: Int) -> Change {
        let block = lineBlock(text, selection)
        var (lines, trailing) = lines(of: text.substring(with: block))
        let caretColumn = selection.location - block.location
        var caretShift = 0
        for index in lines.indices {
            let utf16 = lines[index].utf16
            let removed = utf16.first == 0x09 ? 1 : utf16.prefix(tabWidth).prefix { $0 == 0x20 }.count
            guard removed > 0 else { continue }
            lines[index] = (lines[index] as NSString).replacingCharacters(in: NSRange(location: 0, length: removed), with: "")
            if index == 0 { caretShift = -min(removed, caretColumn) }
        }
        return change(block, lines, trailing: trailing, selection: selection, caretShift: caretShift)
    }

    /// What Return inserts at `caret`: a newline plus the current line's
    /// indentation, one level more after an opening `{`, `[`, `(` or a
    /// trailing `:` (a YAML mapping key, a Python block). Between a bracket
    /// pair the closing bracket moves to its own line. Returns the text and
    /// where the caret goes, relative to `caret`.
    public static func newline(_ text: NSString, caret: Int, unit: String) -> (text: String, caretOffset: Int) {
        let lineStart = text.lineRange(for: NSRange(location: caret, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: caret - lineStart))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let last = before.trimmingCharacters(in: .whitespaces).last
        let next: Character? = caret < text.length ? Character(UnicodeScalar(text.character(at: caret)) ?? " ") : nil
        let pairs: [Character: Character] = ["{": "}", "[": "]", "(": ")"]
        if let last, let closer = pairs[last], next == closer {
            let opened = "\n" + indent + unit
            return (opened + "\n" + indent, opened.utf16.count)
        }
        let deeper = last.map { pairs[$0] != nil || $0 == ":" } ?? false
        let inserted = "\n" + indent + (deeper ? unit : "")
        return (inserted, inserted.utf16.count)
    }

    /// What Tab inserts at `caret`: a tab, or spaces up to the next tab stop.
    public static func tab(_ text: NSString, caret: Int, tabWidth: Int, insertSpaces: Bool) -> String {
        guard insertSpaces else { return "\t" }
        let lineStart = text.lineRange(for: NSRange(location: caret, length: 0)).location
        var column = 0
        for offset in lineStart..<caret {
            column = text.character(at: offset) == 0x09 ? (column / tabWidth + 1) * tabWidth : column + 1
        }
        return String(repeating: " ", count: tabWidth - column % tabWidth)
    }

    /// One level of indentation.
    public static func indentUnit(tabWidth: Int, insertSpaces: Bool) -> String {
        insertSpaces ? String(repeating: " ", count: tabWidth) : "\t"
    }
}
