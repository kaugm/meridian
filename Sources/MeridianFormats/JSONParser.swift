import MeridianCore

/// A problem found in JSON text, at a UTF-8 byte offset.
public struct JSONIssue: Error, Equatable, Sendable {
    /// A plain sentence: "Expected ',' or '}' after property value".
    public let message: String
    /// Where it is, in UTF-8 bytes from the start.
    public let offset: Int
    /// How many bytes it covers; 0 for a point.
    public let length: Int

    init(_ message: String, at offset: Int, length: Int = 0) {
        self.message = message
        self.offset = offset
        self.length = length
    }
}

/// The result of checking JSON text: the first syntax error, if any, and
/// warnings (duplicate keys) found before it.
public struct JSONCheck: Sendable {
    public var error: JSONIssue?
    public var warnings: [JSONIssue]
}

/// A strict RFC 8259 JSON parser (ADR 0003).
///
/// Foundation's `JSONSerialization` gives no usable error positions and
/// loses key order and number spelling, so Meridian has its own. One pass
/// over the UTF-8 bytes checks the syntax and records where each object
/// and array starts and ends; that index is all `JSONDocument` needs to
/// walk the value lazily later, decoding only what is looked at. The pass
/// is iterative (an explicit stack rather than recursion), so absurdly
/// deep nesting fails cleanly instead of overflowing the stack.
///
/// Errors say what was expected where, in words a person can act on
/// ("Trailing comma: expected a property name before '}'"); the first one
/// stops the parse, as in every strict JSON parser. Duplicate keys are
/// legal JSON but nearly always a mistake, so they are warnings.
public enum JSONParser {
    /// Checks `text`, also looking for duplicate keys.
    public static func check(_ text: String) -> JSONCheck {
        var text = text
        return text.withUTF8 { bytes in
            var scanner = JSONScanner(bytes, checksDuplicates: true, recordsContainers: false)
            do throws(JSONIssue) {
                try scanner.run()
                return JSONCheck(error: nil, warnings: scanner.warnings)
            } catch {
                return JSONCheck(error: error, warnings: scanner.warnings)
            }
        }
    }

    /// The problems in `text` as the editor shows them: the syntax error,
    /// if any, then duplicate-key warnings (at most 100).
    public static func diagnostics(for text: String) -> [Diagnostic] {
        let result = check(text)
        var issues = result.warnings.prefix(100).map { ($0, Diagnostic.Severity.warning) }
        if let error = result.error { issues.append((error, .error)) }
        return diagnostics(issues, in: text, source: "JSON")
    }

    /// Converts byte-offset issues to editor positions in one pass.
    static func diagnostics(_ issues: [(JSONIssue, Diagnostic.Severity)], in text: String,
                            source: String) -> [Diagnostic] {
        var text = text
        return text.withUTF8 { bytes in
            var positions = TextPositions(bytes)
            let sorted = issues.sorted { $0.0.offset < $1.0.offset }
            let diagnostics = sorted.map { issue, severity in
                let (line, column) = positions.position(of: issue.offset)
                let end = min(issue.offset + issue.length, bytes.count)
                let length = TextPositions.utf16Count(bytes, from: issue.offset, to: end)
                return Diagnostic(severity: severity, message: issue.message, line: line, column: column,
                                  length: length, source: source)
            }
            return Diagnostic.ordered(diagnostics)
        }
    }
}

// MARK: - Scanner

/// The parse itself: a state machine over the bytes. Shared by
/// `JSONParser.check` (duplicate keys, no index) and `JSONDocument`
/// (the container index, no duplicate check).
struct JSONScanner {
    private let bytes: UnsafeBufferPointer<UInt8>
    private let checksDuplicates: Bool
    private let recordsContainers: Bool
    private var index = 0

    /// Start offsets of objects and arrays, in document order (so sorted),
    /// and the offsets of their closing brackets.
    private(set) var containerStarts: [Int] = []
    private(set) var containerEnds: [Int] = []
    private(set) var warnings: [JSONIssue] = []

    /// One open object or array.
    private struct Open {
        let isObject: Bool
        /// Its slot in `containerStarts`.
        let slot: Int
        /// The keys seen so far, when checking duplicates.
        var keys: Set<String> = []
    }

    private enum Expecting {
        case value
        /// A value or ']' right after '['.
        case firstElement
        /// A key or '}' right after '{'.
        case firstKey
        /// A key after ','.
        case key
        case colon
        case commaOrClose
        case end
    }

    init(_ bytes: UnsafeBufferPointer<UInt8>, checksDuplicates: Bool, recordsContainers: Bool) {
        self.bytes = bytes
        self.checksDuplicates = checksDuplicates
        self.recordsContainers = recordsContainers
    }

    /// Checks the whole text; throws the first syntax error.
    mutating func run() throws(JSONIssue) {
        var stack: [Open] = []
        var expecting = Expecting.value
        skipWhitespace()
        if index == bytes.count { throw JSONIssue("Empty document: expected a value", at: index) }

        while true {
            skipWhitespace()
            let atEnd = index == bytes.count
            let byte: UInt8 = atEnd ? 0 : bytes[index]
            switch expecting {
            case .value, .firstElement:
                if atEnd { throw endOfFile("a value") }
                if byte == UInt8(ascii: "]"), expecting == .firstElement {
                    close(&stack, &expecting)
                    continue
                }
                switch byte {
                case UInt8(ascii: "{"):
                    open(&stack, isObject: true)
                    expecting = .firstKey
                    continue
                case UInt8(ascii: "["):
                    open(&stack, isObject: false)
                    expecting = .firstElement
                    continue
                case UInt8(ascii: "\""):
                    _ = try scanString()
                case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                    try scanNumber()
                case UInt8(ascii: "t"), UInt8(ascii: "f"), UInt8(ascii: "n"):
                    try scanLiteral()
                case UInt8(ascii: "]"), UInt8(ascii: "}"):
                    let close = Character(UnicodeScalar(byte))
                    if stack.last.map({ ($0.isObject ? "}" : "]") == close }) == true {
                        throw JSONIssue("Trailing comma: expected a value before '\(close)'", at: index)
                    }
                    throw JSONIssue("Unexpected '\(close)': expected a value", at: index)
                default:
                    throw unexpected(expected: "a value")
                }
                expecting = stack.isEmpty ? .end : .commaOrClose

            case .firstKey, .key:
                if atEnd { throw endOfFile(expecting == .firstKey ? "a property name or '}'" : "a property name") }
                if byte == UInt8(ascii: "}") {
                    if expecting == .key {
                        throw JSONIssue("Trailing comma: expected a property name before '}'", at: index)
                    }
                    close(&stack, &expecting)
                    continue
                }
                guard byte == UInt8(ascii: "\"") else {
                    if byte == UInt8(ascii: "'") { throw JSONIssue("Strings must use double quotes", at: index) }
                    if isWordByte(byte) { throw JSONIssue("Property names must be in double quotes", at: index) }
                    if byte == UInt8(ascii: "/") { throw JSONIssue("Comments aren't allowed in JSON", at: index) }
                    throw JSONIssue("Expected a property name in double quotes", at: index)
                }
                let start = index
                let hasEscapes = try scanString()
                if checksDuplicates { noteKey(from: start, hasEscapes: hasEscapes, in: &stack) }
                expecting = .colon

            case .colon:
                guard !atEnd else { throw endOfFile("':'") }
                guard byte == UInt8(ascii: ":") else { throw JSONIssue("Expected ':' after property name", at: index) }
                index += 1
                expecting = .value

            case .commaOrClose:
                let isObject = stack.last?.isObject ?? false
                let closing = isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")
                if atEnd { throw endOfFile(isObject ? "',' or '}'" : "',' or ']'") }
                if byte == UInt8(ascii: ",") {
                    index += 1
                    expecting = isObject ? .key : .value
                } else if byte == closing {
                    close(&stack, &expecting)
                } else if byte == UInt8(ascii: "/") {
                    throw JSONIssue("Comments aren't allowed in JSON", at: index)
                } else {
                    throw JSONIssue(isObject ? "Expected ',' or '}' after property value"
                                             : "Expected ',' or ']' after array element", at: index)
                }

            case .end:
                if atEnd { return }
                if byte == UInt8(ascii: "/") { throw JSONIssue("Comments aren't allowed in JSON", at: index) }
                throw JSONIssue("Unexpected content after the end of the document", at: index)
            }
        }
    }

    // MARK: Containers

    private mutating func open(_ stack: inout [Open], isObject: Bool) {
        if recordsContainers {
            containerStarts.append(index)
            containerEnds.append(-1)
        }
        stack.append(Open(isObject: isObject, slot: containerStarts.count - 1))
        index += 1
    }

    private mutating func close(_ stack: inout [Open], _ expecting: inout Expecting) {
        let open = stack.removeLast()
        if recordsContainers { containerEnds[open.slot] = index }
        index += 1
        expecting = stack.isEmpty ? .end : .commaOrClose
    }

    /// Records a key of the innermost object and warns when it was seen
    /// before. Keys are compared decoded, so `"a"` and `"a"` match.
    private mutating func noteKey(from start: Int, hasEscapes: Bool, in stack: inout [Open]) {
        guard !stack.isEmpty else { return }
        let raw = UnsafeBufferPointer(rebasing: bytes[(start + 1)..<(index - 1)])
        let key = hasEscapes ? JSONStrings.decode(raw) : String(decoding: raw, as: UTF8.self)
        if !stack[stack.count - 1].keys.insert(key).inserted {
            warnings.append(JSONIssue("Duplicate key \"\(key)\"", at: start, length: index - start))
        }
    }

    // MARK: Scalars

    private mutating func skipWhitespace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x0A, 0x0D, 0x09: index += 1
            default: return
            }
        }
    }

    /// Scans a string from its opening quote to just past its closing one.
    /// Returns whether it had escapes.
    private mutating func scanString() throws(JSONIssue) -> Bool {
        let start = index
        index += 1
        var hasEscapes = false
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "\""):
                index += 1
                return hasEscapes
            case UInt8(ascii: "\\"):
                hasEscapes = true
                guard index + 1 < bytes.count else { throw JSONIssue("Unterminated string", at: start) }
                let escaped = bytes[index + 1]
                switch escaped {
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"), UInt8(ascii: "b"),
                     UInt8(ascii: "f"), UInt8(ascii: "n"), UInt8(ascii: "r"), UInt8(ascii: "t"):
                    index += 2
                case UInt8(ascii: "u"):
                    for offset in 2...5 {
                        guard index + offset < bytes.count, JSONStrings.hexValue(bytes[index + offset]) != nil else {
                            throw JSONIssue("Invalid Unicode escape: '\\u' needs four hex digits", at: index, length: 2)
                        }
                    }
                    index += 6
                default:
                    let shown = escaped < 0x20 || escaped >= 0x80 ? "" : " '\\\(Character(UnicodeScalar(escaped)))'"
                    throw JSONIssue("Invalid escape sequence\(shown)", at: index, length: 2)
                }
            case 0x0A, 0x0D:
                throw JSONIssue("Unterminated string", at: start)
            case 0x00..<0x20:
                throw JSONIssue("Control characters must be escaped in strings", at: index, length: 1)
            default:
                index += 1
            }
        }
        throw JSONIssue("Unterminated string", at: start)
    }

    /// `-? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE] [+-]? [0-9]+)?`, followed by
    /// a delimiter.
    private mutating func scanNumber() throws(JSONIssue) {
        let start = index
        if bytes[index] == UInt8(ascii: "-") {
            index += 1
            guard index < bytes.count, isDigit(bytes[index]) else {
                throw JSONIssue("Expected a digit after '-'", at: index)
            }
        }
        if bytes[index] == UInt8(ascii: "0") {
            index += 1
            if index < bytes.count, isDigit(bytes[index]) {
                throw JSONIssue("Numbers can't have leading zeros", at: start, length: index - start + 1)
            }
        } else {
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            guard index < bytes.count, isDigit(bytes[index]) else { throw JSONIssue("Expected a digit after '.'", at: index) }
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] | 0x20 == UInt8(ascii: "e") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            guard index < bytes.count, isDigit(bytes[index]) else {
                throw JSONIssue("Expected a digit in the exponent", at: index)
            }
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        if index < bytes.count, isWordByte(bytes[index]) || bytes[index] == UInt8(ascii: ".") {
            throw JSONIssue("Invalid number", at: start, length: wordEnd(from: start) - start)
        }
    }

    /// `true`, `false` or `null`, not followed by more of a word.
    private mutating func scanLiteral() throws(JSONIssue) {
        let end = wordEnd(from: index)
        let word = String(decoding: UnsafeBufferPointer(rebasing: bytes[index..<end]), as: UTF8.self)
        guard word == "true" || word == "false" || word == "null" else {
            throw JSONIssue("Unexpected '\(word)': JSON's literals are true, false and null", at: index, length: end - index)
        }
        index = end
    }

    /// An error for the byte at `index` where `expected` should be, naming
    /// the usual mistakes (single quotes, comments, bare words).
    private func unexpected(expected: String) -> JSONIssue {
        let byte = bytes[index]
        if byte == UInt8(ascii: "'") { return JSONIssue("Strings must use double quotes", at: index) }
        if byte == UInt8(ascii: "/") { return JSONIssue("Comments aren't allowed in JSON", at: index) }
        if byte == UInt8(ascii: "+") { return JSONIssue("Numbers can't start with '+'", at: index, length: 1) }
        if byte == UInt8(ascii: ".") { return JSONIssue("Numbers must start with a digit", at: index, length: 1) }
        if isWordByte(byte) {
            let end = wordEnd(from: index)
            let word = String(decoding: UnsafeBufferPointer(rebasing: bytes[index..<end]), as: UTF8.self)
            return JSONIssue("Unexpected '\(word)': JSON's literals are true, false and null", at: index, length: end - index)
        }
        if byte < 0x80 {
            let hex = String(byte, radix: 16, uppercase: true)
            let shown = byte < 0x20 ? "U+00" + (hex.count < 2 ? "0" : "") + hex : String(Character(UnicodeScalar(byte)))
            return JSONIssue("Unexpected '\(shown)': expected \(expected)", at: index, length: 1)
        }
        return JSONIssue("Unexpected character: expected \(expected)", at: index, length: 1)
    }

    private func endOfFile(_ expected: String) -> JSONIssue {
        JSONIssue("Unexpected end of file: expected \(expected)", at: bytes.count)
    }

    private func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }

    private func isWordByte(_ byte: UInt8) -> Bool {
        isDigit(byte) || (byte | 0x20 >= UInt8(ascii: "a") && byte | 0x20 <= UInt8(ascii: "z"))
            || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "+")
    }

    private func wordEnd(from start: Int) -> Int {
        var end = start
        while end < bytes.count, isWordByte(bytes[end]) || bytes[end] == UInt8(ascii: ".") || bytes[end] == UInt8(ascii: "-") {
            end += 1
        }
        return max(end, start + 1)
    }
}

// MARK: - Strings

/// Decoding JSON string contents, shared by the scanner (duplicate keys)
/// and the DOM (values on access).
enum JSONStrings {
    static func hexValue(_ byte: UInt8) -> UInt32? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): UInt32(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"): UInt32(byte - UInt8(ascii: "a") + 10)
        case UInt8(ascii: "A")...UInt8(ascii: "F"): UInt32(byte - UInt8(ascii: "A") + 10)
        default: nil
        }
    }

    /// The text of a string's contents (between the quotes), escapes
    /// resolved. A lone surrogate becomes U+FFFD.
    static func decode(_ raw: UnsafeBufferPointer<UInt8>) -> String {
        guard raw.contains(UInt8(ascii: "\\")) else { return String(decoding: raw, as: UTF8.self) }
        var out: [UInt8] = []
        out.reserveCapacity(raw.count)
        var index = 0
        func hex4(at position: Int) -> UInt32? {
            guard position + 4 <= raw.count else { return nil }
            var value: UInt32 = 0
            for offset in 0..<4 {
                guard let digit = hexValue(raw[position + offset]) else { return nil }
                value = value << 4 | digit
            }
            return value
        }
        func append(_ scalar: UInt32) {
            let scalar = Unicode.Scalar(scalar) ?? "\u{FFFD}"
            out.append(contentsOf: String(scalar).utf8)
        }
        while index < raw.count {
            let byte = raw[index]
            guard byte == UInt8(ascii: "\\"), index + 1 < raw.count else {
                out.append(byte)
                index += 1
                continue
            }
            let escaped = raw[index + 1]
            index += 2
            switch escaped {
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "u"):
                guard let unit = hex4(at: index) else { continue }
                index += 4
                if (0xD800..<0xDC00).contains(unit), index + 6 <= raw.count,
                   raw[index] == UInt8(ascii: "\\"), raw[index + 1] == UInt8(ascii: "u"),
                   let low = hex4(at: index + 2), (0xDC00..<0xE000).contains(low) {
                    index += 6
                    append(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00))
                } else {
                    append(unit)
                }
            default: out.append(escaped)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
