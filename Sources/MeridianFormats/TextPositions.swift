/// Turns UTF-8 byte offsets into the editor's positions: 1-based lines and
/// 1-based columns in UTF-16 units.
///
/// The parsers work on UTF-8 bytes, which is fast and exact, but the editor
/// (NSString) counts UTF-16 units. Only the places that get reported are
/// converted: one error, a few warnings, the outline's entries. Asking for
/// offsets in increasing order (an outline walk) costs one pass over the
/// text in all; an earlier offset starts again from the top.
struct TextPositions {
    private let bytes: UnsafeBufferPointer<UInt8>
    /// The byte offset reached so far, the line it is on and where that
    /// line starts.
    private var offset = 0
    private var line = 1
    private var lineStart = 0

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    /// The line and UTF-16 column of `target` (clamped to the text).
    mutating func position(of target: Int) -> (line: Int, column: Int) {
        let target = min(max(target, 0), bytes.count)
        if target < offset { offset = 0; line = 1; lineStart = 0 }
        while offset < target {
            if bytes[offset] == 0x0A {
                line += 1
                lineStart = offset + 1
            }
            offset += 1
        }
        return (line, Self.utf16Count(bytes, from: lineStart, to: target) + 1)
    }

    /// The number of UTF-16 units the bytes in `start..<end` decode to:
    /// one per character start, two for four-byte sequences (surrogate
    /// pairs). Continuation bytes count nothing.
    static func utf16Count(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> Int {
        var count = 0
        var index = start
        while index < end {
            let byte = bytes[index]
            if byte & 0xC0 != 0x80 { count += byte >= 0xF0 ? 2 : 1 }
            index += 1
        }
        return count
    }

    /// The UTF-8 offset of a UTF-16 offset in `text`, clamped to its end.
    static func utf8Offset(ofUTF16 offset: Int, in text: String) -> Int {
        // A position inside a surrogate pair rounds down to the character.
        var units = 0
        var bytes = 0
        for scalar in text.unicodeScalars {
            let width = scalar.utf16.count
            if units + width > offset { break }
            units += width
            bytes += scalar.utf8.count
        }
        return bytes
    }

    /// The UTF-16 offset of a UTF-8 offset in `text`, clamped to its end.
    static func utf16Offset(ofUTF8 offset: Int, in text: String) -> Int {
        let utf8 = text.utf8
        let index = utf8.index(utf8.startIndex, offsetBy: max(0, offset), limitedBy: utf8.endIndex) ?? utf8.endIndex
        return text.utf16.distance(from: text.utf16.startIndex, to: index)
    }
}
