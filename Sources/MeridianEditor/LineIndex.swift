import Foundation

/// The UTF-16 offset where each line starts, kept up to date edit by edit.
///
/// The gutter, the status strip (line:column) and Go to Line all need to
/// turn offsets into line numbers and back. Scanning a 5 MB buffer for
/// newlines on every keystroke would cost milliseconds, so an edit only
/// rescans the edited span and shifts the offsets after it. Lines end at
/// `\n` only: buffers are normalized on load (`TextFile`).
public struct LineIndex: Equatable, Sendable {
    /// `starts[i]` is where line `i` (0-based) begins. Never empty: an empty
    /// text has one line starting at 0.
    public private(set) var starts: [Int] = [0]

    public init() {}

    /// Indexes all of `string`.
    public init(_ string: NSString) {
        Self.scan(string, NSRange(location: 0, length: string.length), into: &starts)
    }

    /// The number of lines (a trailing newline starts one more, empty line).
    public var lineCount: Int { starts.count }

    // MARK: Lookup

    /// The 0-based line containing `offset`.
    public func line(containing offset: Int) -> Int {
        max(0, firstStart(after: offset) - 1)
    }

    /// The offset where 0-based `line` starts, clamped to the last line.
    public func start(ofLine line: Int) -> Int {
        starts[min(max(line, 0), starts.count - 1)]
    }

    /// The index of the first start greater than `offset`.
    private func firstStart(after offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The length of the longest line (UTF-16 units, newline excluded),
    /// for sizing the view when lines don't wrap.
    public func longestLine(textLength: Int) -> Int {
        var longest = 0
        var previous = 0
        for start in starts.dropFirst() {
            longest = max(longest, start - previous - 1)
            previous = start
        }
        return max(longest, textLength - previous)
    }

    /// The longest of the lines from `firstLine` through `lastLine`.
    public func longestLine(from firstLine: Int, through lastLine: Int, textLength: Int) -> Int {
        var longest = 0
        for line in max(0, firstLine)...min(lastLine, starts.count - 1) {
            let end = line + 1 < starts.count ? starts[line + 1] - 1 : textLength
            longest = max(longest, end - starts[line])
        }
        return longest
    }

    // MARK: Updating

    /// Applies an edit, given as `NSTextStorage` reports it: `editedRange` is
    /// the new text's range in `string` (the text after the edit) and
    /// `delta` its change in length.
    public mutating func update(editedRange: NSRange, delta: Int, in string: NSString) {
        let oldEnd = NSMaxRange(editedRange) - delta
        // Starts inside the old edited span (after a newline that was
        // replaced) go; starts after it move by `delta`.
        let low = firstStart(after: editedRange.location)
        let high = firstStart(after: oldEnd)
        var inserted: [Int] = []
        Self.scan(string, editedRange, into: &inserted)
        starts.replaceSubrange(low..<high, with: inserted)
        if delta != 0 {
            let from = low + inserted.count
            starts.withUnsafeMutableBufferPointer { buffer in
                for index in from..<buffer.count { buffer[index] += delta }
            }
        }
    }

    /// Appends the start of each line that begins after a `\n` in `range`.
    private static func scan(_ string: NSString, _ range: NSRange, into starts: inout [Int]) {
        let chunk = 8192
        var buffer = [unichar](repeating: 0, count: chunk)
        var location = range.location
        let end = NSMaxRange(range)
        while location < end {
            let length = min(chunk, end - location)
            buffer.withUnsafeMutableBufferPointer { pointer in
                string.getCharacters(pointer.baseAddress!, range: NSRange(location: location, length: length))
                for index in 0..<length where pointer[index] == 0x0A {
                    starts.append(location + index + 1)
                }
            }
            location += length
        }
    }
}
