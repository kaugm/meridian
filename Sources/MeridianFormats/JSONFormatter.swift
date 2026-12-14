/// Format Document and Minify for JSON (ADR 0003).
///
/// Both are rewrites of the token stream, never a round trip through a
/// data model: the tokens (strings, numbers, literals, brackets) are copied
/// byte for byte and only the whitespace between them changes. So keys keep
/// their order, `1.50e+3` stays `1.50e+3`, and escapes stay as written.
/// Invalid JSON is refused with its syntax error, since there is no safe
/// way to lay out text that doesn't parse.
///
/// Because only whitespace changes, the n-th token before is the n-th token
/// after, which is how the caret keeps its place: it moves with the token
/// it was in (or the next one, if it was in whitespace).
public enum JSONFormatter {
    public enum Style: Equatable, Sendable {
        /// One member or element per line, nested by `indent` (spaces or a tab).
        case pretty(indent: String)
        /// No whitespace at all.
        case minified
    }

    public struct Result: Sendable {
        public let text: String
        /// The caret's new UTF-16 offset, when one was given.
        public let caret: Int?
    }

    /// Formats `text`; `caret` is a UTF-16 offset to carry over. A final
    /// newline is kept if the text had one.
    public static func format(_ text: String, style: Style, caret: Int? = nil) throws(JSONIssue) -> Result {
        if let error = JSONParser.check(text).error { throw error }
        let caretByte = caret.map { TextPositions.utf8Offset(ofUTF16: $0, in: text) }
        var input = text
        let (output, newCaretByte) = input.withUTF8 { bytes in
            rewrite(bytes, style: style, caret: caretByte)
        }
        var result = String(decoding: output, as: UTF8.self)
        if text.hasSuffix("\n") { result += "\n" }
        let newCaret = newCaretByte.map { TextPositions.utf16Offset(ofUTF8: $0, in: result) }
        return Result(text: result, caret: newCaret)
    }

    /// The token rewrite itself, over valid JSON.
    private static func rewrite(_ bytes: UnsafeBufferPointer<UInt8>, style: Style,
                                caret: Int?) -> (output: [UInt8], caret: Int?) {
        var output: [UInt8] = []
        output.reserveCapacity(style == .minified ? bytes.count : bytes.count * 2)
        let indent: [UInt8] = if case .pretty(let unit) = style { Array(unit.utf8) } else { [] }
        let pretty = style != .minified
        var depth = 0
        var newCaret: Int?
        var index = 0

        func newline() {
            output.append(0x0A)
            for _ in 0..<depth { output.append(contentsOf: indent) }
        }

        while index < bytes.count {
            let byte = bytes[index]
            if JSONDocument.isWhitespace(byte) {
                index += 1
                continue
            }
            let start = index
            let end = tokenEnd(bytes, from: start)
            // Layout before the token.
            if pretty, byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                depth -= 1
                if !isEmptyContainer(output) { newline() }
            }
            let tokenStart = output.count
            if let caret, newCaret == nil, caret < end || (end == bytes.count && caret >= end) {
                newCaret = caret <= start ? tokenStart : tokenStart + min(caret - start, end - start)
            }
            output.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[start..<end]))
            // Layout after the token.
            if pretty {
                switch byte {
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    let next = nextToken(bytes, from: end)
                    if next != UInt8(ascii: "}") && next != UInt8(ascii: "]") { newline() }
                case UInt8(ascii: ","):
                    newline()
                case UInt8(ascii: ":"):
                    output.append(0x20)
                default:
                    break
                }
            }
            index = end
        }
        if let caret, newCaret == nil { newCaret = caret <= 0 ? 0 : output.count }
        return (output, newCaret)
    }

    /// Whether the output ends with an opening bracket, so a closing one
    /// right after makes `{}` or `[]`.
    private static func isEmptyContainer(_ output: [UInt8]) -> Bool {
        output.last == UInt8(ascii: "{") || output.last == UInt8(ascii: "[")
    }

    /// The first byte of the next token after `index`, or 0 at the end.
    private static func nextToken(_ bytes: UnsafeBufferPointer<UInt8>, from index: Int) -> UInt8 {
        var index = index
        while index < bytes.count, JSONDocument.isWhitespace(bytes[index]) { index += 1 }
        return index < bytes.count ? bytes[index] : 0
    }

    /// Just past the token starting at `start`: one byte for punctuation,
    /// the closing quote for a string, a delimiter for numbers and literals.
    private static func tokenEnd(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        switch bytes[start] {
        case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "["), UInt8(ascii: "]"),
             UInt8(ascii: ","), UInt8(ascii: ":"):
            return start + 1
        case UInt8(ascii: "\""):
            var index = start + 1
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\\"): index += 2
                case UInt8(ascii: "\""): return index + 1
                default: index += 1
                }
            }
            return bytes.count
        default:
            var index = start
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: ","), UInt8(ascii: ":"), UInt8(ascii: "]"), UInt8(ascii: "}"),
                     UInt8(ascii: "["), UInt8(ascii: "{"), 0x20, 0x0A, 0x0D, 0x09:
                    return index
                default: index += 1
                }
            }
            return index
        }
    }
}
