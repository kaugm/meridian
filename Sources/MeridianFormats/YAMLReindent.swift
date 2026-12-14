import Foundation
import Yams

/// Format › Re-indent for YAML: every nesting level becomes `width` spaces.
///
/// It never round-trips through a data model (ADR 0003): it changes only
/// the leading spaces of lines (and the spaces after a sequence's `-`), so
/// comments, anchors, quoting, block scalars and flow collections stay as
/// written. Each line's level comes from the block structure, followed
/// line by line the way YAML's indentation rules nest:
///
/// - a stack of open levels maps each original indentation to its new one;
///   a deeper line opens a level one step in, a shallower one closes levels;
/// - `- ` opens a level for what follows the dash, two columns in, so
///   `-   name: x` becomes `- name: x` with its siblings lined up under it;
/// - a block scalar (`|`, `>`) keeps its lines' relative indentation,
///   moved to one step inside its key or dash;
/// - lines continuing a flow collection or quoted scalar move by the same
///   amount as the line that opened it;
/// - a comment takes the indentation of the line it describes: the next
///   one when they line up, else the previous one.
///
/// It is offered only for YAML that parses, and it checks its own work:
/// the result must parse to the same documents and differ only in
/// whitespace, or nothing changes. Explicit indentation indicators (`|2`)
/// tie content to a fixed column, so files using them are left alone.
public enum YAMLReindent {
    public enum Failure: Error, Equatable, Sendable {
        /// The YAML doesn't parse; the message is the error's.
        case invalid(String)
        /// Something it won't touch, such as `|2`.
        case unsupported(String)
        /// The result would mean something else (a bug here, refused).
        case changedMeaning

        public var message: String {
            switch self {
            case .invalid(let message): "The YAML has an error: \(message)"
            case .unsupported(let message): message
            case .changedMeaning: "Re-indenting would change what this YAML means, so it was left as it is."
            }
        }
    }

    /// `text` with each level `width` spaces deep.
    public static func reindent(_ text: String, width: Int) throws(Failure) -> String {
        let original: [Node]
        do {
            original = try YAMLValidator.compose(text)
        } catch {
            let message = YAMLValidator.analyze(text).diagnostics.first?.message ?? "\(error)"
            throw .invalid(message)
        }
        var reindenter = Reindenter(width: max(1, width))
        let output = try reindenter.run(text)
        guard output.filter({ !$0.isWhitespace }) == text.filter({ !$0.isWhitespace }),
              (try? YAMLValidator.compose(output)) == original else {
            throw .changedMeaning
        }
        return output
    }
}

extension YAMLReindent {
    /// Where a caret at UTF-16 `offset` in `old` belongs in its re-indented
    /// `new`: re-indenting keeps every line, so the caret stays on its line
    /// and moves with the line's indentation.
    public static func mapOffset(_ offset: Int, from old: String, to new: String) -> Int {
        let oldText = old as NSString
        let newText = new as NSString
        let offset = min(max(offset, 0), oldText.length)
        let oldLine = oldText.lineRange(for: NSRange(location: offset, length: 0))
        let lineNumber = oldText.substring(to: oldLine.location).count { $0 == "\n" }
        return mapWithinLine(offset - oldLine.location, oldText.substring(with: oldLine),
                             start: lineStart(lineNumber, in: newText), in: newText)
    }

    private static func lineStart(_ line: Int, in text: NSString) -> Int {
        var start = 0
        var remaining = line
        while remaining > 0 {
            let next = text.range(of: "\n", range: NSRange(location: start, length: text.length - start))
            guard next.location != NSNotFound else { return text.length }
            start = next.location + 1
            remaining -= 1
        }
        return start
    }

    /// The caret's column moves with the indentation (and stays in it, if
    /// it was there).
    private static func mapWithinLine(_ column: Int, _ oldLine: String, start: Int, in text: NSString) -> Int {
        let newLineRange = text.lineRange(for: NSRange(location: start, length: 0))
        let newLine = text.substring(with: newLineRange)
        let oldIndent = oldLine.prefix { $0 == " " }.utf16.count
        let newIndent = newLine.prefix { $0 == " " }.utf16.count
        let content = newLine.hasSuffix("\n") ? newLineRange.length - 1 : newLineRange.length
        let mapped = column < oldIndent ? min(column, newIndent) : column - oldIndent + newIndent
        return start + min(max(mapped, 0), content)
    }
}

// MARK: - Line rewriter

/// The line-by-line pass behind `YAMLReindent`.
private struct Reindenter {
    let width: Int

    /// An open block level: where its lines were, and where they go.
    private struct Level {
        let original: Int
        let new: Int
    }

    /// Open flow brackets and an open quote, carried across lines.
    private struct ScanState {
        var depth = 0
        var quote: Character?
        var isOpen: Bool { depth > 0 || quote != nil }
    }

    private enum Mode {
        case normal
        /// Inside a block scalar owned by a key or dash at `ownerOriginal`
        /// (moved to `ownerNew`); `base` is its first content line's indent.
        case block(ownerOriginal: Int, ownerNew: Int, base: Int?)
        /// Inside a multi-line flow collection or quoted scalar.
        case continuation(delta: Int, state: ScanState)
    }

    private var stack: [Level] = []
    private var mode = Mode.normal
    private var lines: [[Character]] = []
    private var output: [String] = []
    /// Comment lines waiting for the next content line (index, indent).
    private var pendingComments: [(index: Int, indent: Int)] = []
    private var pendingStack: [Level] = []
    private var previous: Level?

    init(width: Int) {
        self.width = width
    }

    mutating func run(_ text: String) throws(YAMLReindent.Failure) -> String {
        lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(Array.init)
        output = lines.map { String($0) }
        for index in lines.indices {
            try process(index)
        }
        flushComments(next: nil)
        return output.joined(separator: "\n")
    }

    // MARK: Lines

    private mutating func process(_ index: Int) throws(YAMLReindent.Failure) {
        let line = lines[index]
        let indent = line.prefix { $0 == " " }.count
        let isBlank = line.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }

        switch mode {
        case .block(let ownerOriginal, let ownerNew, let base):
            if isBlank {
                let spaces = line.prefix { $0 == " " }.count
                if let base, spaces > base {
                    output[index] = Self.spaces(ownerNew + width + spaces - base)
                } else {
                    output[index] = ""
                }
                return
            }
            if indent > ownerOriginal {
                let base = base ?? indent
                mode = .block(ownerOriginal: ownerOriginal, ownerNew: ownerNew, base: base)
                output[index] = Self.spaces(max(0, ownerNew + width + indent - base)) + String(line[indent...])
                return
            }
            mode = .normal
        case .continuation(let delta, var state):
            if isBlank {
                output[index] = ""
                return
            }
            output[index] = Self.spaces(max(0, indent + delta)) + String(line[indent...])
            _ = scan(line, from: indent, state: &state)
            mode = state.isOpen ? .continuation(delta: delta, state: state) : .normal
            return
        case .normal:
            break
        }

        if isBlank {
            output[index] = ""
            return
        }
        if line.prefix(while: { $0 == " " || $0 == "\t" }).contains("\t") {
            throw .unsupported("A line is indented with a tab.")
        }
        if indent == 0, isDocumentMarker(line) {
            try documentMarker(line)
            return
        }
        if line[indent] == "#" {
            if pendingComments.isEmpty { pendingStack = stack }
            pendingComments.append((index, indent))
            return
        }
        try content(index, indent: indent)
    }

    /// `---`, `...` and `%` directives end the levels of a document.
    private func isDocumentMarker(_ line: [Character]) -> Bool {
        let start = String(line.prefix(4))
        return start == "---" || start.hasPrefix("--- ") || start == "..." || start.hasPrefix("... ")
            || line.first == "%"
    }

    private mutating func documentMarker(_ line: [Character]) throws(YAMLReindent.Failure) {
        let rest = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        if line.first != "%", !rest.isEmpty, !rest.hasPrefix("#") {
            throw .unsupported("Content on a document marker line (\(String(line.prefix(3))) …) isn't re-indented.")
        }
        flushComments(next: nil)
        stack = []
        previous = nil
    }

    /// A line of content in block context: place it, normalize its dashes,
    /// then see whether it opens a block scalar, flow collection or quote.
    private mutating func content(_ index: Int, indent: Int) throws(YAMLReindent.Failure) {
        let line = lines[index]
        while let top = stack.last, top.original > indent { stack.removeLast() }
        let new: Int
        if let top = stack.last, top.original == indent {
            new = top.new
        } else {
            new = stack.last.map { $0.new + width } ?? 0
            stack.append(Level(original: indent, new: new))
        }
        flushComments(next: Level(original: indent, new: new))
        previous = Level(original: indent, new: new)

        // Sequence dashes: `-   x` becomes `- x`, and what follows each dash
        // is a level two columns in.
        var position = indent
        var newPosition = new
        var rebuilt = ""
        var lastDash: Level?
        while position < line.count, line[position] == "-",
              position + 1 == line.count || line[position + 1] == " " {
            var after = position + 1
            while after < line.count, line[after] == " " { after += 1 }
            lastDash = Level(original: position, new: newPosition)
            if after == line.count {
                rebuilt += "-"
                position = after
                break
            }
            rebuilt += "- "
            stack.append(Level(original: after, new: newPosition + 2))
            position = after
            newPosition += 2
        }
        output[index] = Self.spaces(new) + rebuilt + String(line[position...])

        var state = ScanState()
        let indicator = scan(line, from: position, state: &state)
        if state.isOpen {
            mode = .continuation(delta: new - indent, state: state)
        } else if let indicator {
            if indicator.token.contains(where: \.isNumber) {
                throw .unsupported("Block scalars with an explicit indentation indicator (\(indicator.token)) "
                                   + "are kept at their columns, so this file isn't re-indented.")
            }
            let owner = indicator.followsDash ? lastDash ?? Level(original: position, new: newPosition)
                : Level(original: position, new: newPosition)
            mode = .block(ownerOriginal: owner.original, ownerNew: owner.new, base: nil)
        }
    }

    /// Places waiting comment lines: with `next` when they line up with it,
    /// else with the previous content line, else with the level they were at.
    private mutating func flushComments(next: Level?) {
        for (index, indent) in pendingComments {
            let new: Int
            if let next, indent == next.original {
                new = next.new
            } else if let previous, indent == previous.original {
                new = previous.new
            } else if let level = pendingStack.last(where: { $0.original == indent }) {
                new = level.new
            } else {
                new = indent
            }
            output[index] = Self.spaces(new) + String(lines[index][indent...])
        }
        pendingComments = []
    }

    // MARK: Scanning

    /// Follows quotes and flow brackets from `start` to the end of the line
    /// or a comment, updating `state`. Returns the block scalar indicator
    /// the line ends with, if any, and whether it comes straight after the
    /// dash (or anchor and tag) rather than after a key.
    private func scan(_ line: [Character], from start: Int,
                      state: inout ScanState) -> (token: String, followsDash: Bool)? {
        var index = start
        var end = line.count
        while index < line.count {
            let character = line[index]
            if let quote = state.quote {
                if quote == "\"" {
                    if character == "\\" { index += 2; continue }
                    if character == "\"" { state.quote = nil }
                } else if character == "'" {
                    if index + 1 < line.count, line[index + 1] == "'" { index += 2; continue }
                    state.quote = nil
                }
                index += 1
                continue
            }
            switch character {
            case "#" where index == start || line[index - 1] == " ":
                end = index
                index = line.count
                continue
            case "\"", "'":
                if state.depth > 0 || startsScalar(line, at: index, lineStart: start) { state.quote = character }
            case "[", "{":
                if state.depth > 0 || startsScalar(line, at: index, lineStart: start) { state.depth += 1 }
            case "]", "}":
                if state.depth > 0 { state.depth -= 1 }
            default:
                break
            }
            index += 1
        }
        guard !state.isOpen else { return nil }
        return blockIndicator(Array(line[start..<end]))
    }

    /// Whether a quote or bracket at `index` begins a value (after `: `,
    /// `- `, `? `, `[`, `{`, `,`, an anchor or a tag, or at the start)
    /// rather than sitting inside a plain scalar like `don't`.
    private func startsScalar(_ line: [Character], at index: Int, lineStart: Int) -> Bool {
        var before = index - 1
        while before >= lineStart, line[before] == " " { before -= 1 }
        guard before >= lineStart else { return true }
        if ":-[{,?".contains(line[before]) { return before == index - 1 ? line[before] != ":" && line[before] != "-" : true }
        var tokenStart = before
        while tokenStart > lineStart, line[tokenStart - 1] != " " { tokenStart -= 1 }
        return line[tokenStart] == "&" || line[tokenStart] == "!"
    }

    /// The `|`, `>-`, `|+2`… a line's content ends with, if it opens a
    /// block scalar there.
    private func blockIndicator(_ content: [Character]) -> (token: String, followsDash: Bool)? {
        let tokens = String(content).split(separator: " ")
        guard let last = tokens.last, let first = last.first, first == "|" || first == ">",
              last.dropFirst().allSatisfy({ "+-123456789".contains($0) }), last.count <= 3 else { return nil }
        let before = tokens.dropLast()
        // Only anchors and tags between the line's start and the indicator:
        // it is the value of the dash (or of the line's start) itself.
        if before.allSatisfy({ $0.hasPrefix("&") || $0.hasPrefix("!") }) {
            return (String(last), true)
        }
        guard let key = before.last, key.hasSuffix(":") || key.hasPrefix("&") || key.hasPrefix("!") else {
            return nil
        }
        return (String(last), false)
    }

    private static func spaces(_ count: Int) -> String {
        String(repeating: " ", count: count)
    }
}
