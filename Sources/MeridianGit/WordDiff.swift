import Foundation

/// Word-level changes between a removed line and the added line that
/// replaced it, so the diff view can show a *modified* line differently
/// from a pure addition or removal: the changed words get a stronger wash
/// than the rest of the line (ARCHITECTURE §4, Git).
public enum WordDiff {
    /// The changed parts of a pair of lines, as UTF-16 ranges (for
    /// `NSAttributedString`).
    public struct Result: Equatable, Sendable {
        public var removed: [NSRange]
        public var added: [NSRange]

        public init(removed: [NSRange], added: [NSRange]) {
            self.removed = removed
            self.added = added
        }
    }

    /// Lines longer than this many tokens are compared whole: the
    /// quadratic comparison would cost more than the highlight is worth.
    public static let tokenLimit = 400

    /// The tokens that differ between `old` and `new`, by a longest common
    /// subsequence over words, runs of spaces and single punctuation marks.
    /// Adjacent changed tokens merge into one range.
    public static func compare(_ old: String, _ new: String) -> Result {
        let a = tokens(old)
        let b = tokens(new)
        guard a.count <= tokenLimit, b.count <= tokenLimit else {
            return Result(removed: old.isEmpty ? [] : [NSRange(location: 0, length: old.utf16.count)],
                          added: new.isEmpty ? [] : [NSRange(location: 0, length: new.utf16.count)])
        }
        // lengths[i][j]: the LCS length of a[i...] and b[j...].
        var lengths = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lengths[i][j] = a[i].text == b[j].text ? lengths[i + 1][j + 1] + 1
                                                       : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var removed: [NSRange] = []
        var added: [NSRange] = []
        var i = 0
        var j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i].text == b[j].text {
                i += 1
                j += 1
            } else if j < b.count, i == a.count || lengths[i][j + 1] >= lengths[i + 1][j] {
                append(b[j].range, to: &added)
                j += 1
            } else {
                append(a[i].range, to: &removed)
                i += 1
            }
        }
        return Result(removed: removed, added: added)
    }

    /// Pairs the removed and added lines of a hunk that replace each other:
    /// each run of removals directly followed by a run of additions pairs
    /// up line by line, as far as the shorter run goes. Returns the pairs as
    /// indices into `lines`.
    public static func pairs(in lines: [GitDiff.Line]) -> [(removed: Int, added: Int)] {
        var pairs: [(Int, Int)] = []
        var index = 0
        while index < lines.count {
            guard lines[index].kind == .removed else { index += 1; continue }
            let removedStart = index
            while index < lines.count, lines[index].kind == .removed { index += 1 }
            let addedStart = index
            while index < lines.count, lines[index].kind == .added { index += 1 }
            let count = min(addedStart - removedStart, index - addedStart)
            for offset in 0..<count { pairs.append((removedStart + offset, addedStart + offset)) }
        }
        return pairs
    }

    // MARK: Tokens

    private struct Token {
        let text: Substring
        let range: NSRange
    }

    private static func append(_ range: NSRange, to ranges: inout [NSRange]) {
        if let last = ranges.last, NSMaxRange(last) == range.location {
            ranges[ranges.count - 1].length += range.length
        } else {
            ranges.append(range)
        }
    }

    /// Words (letters, digits, `_`), runs of whitespace, and every other
    /// character on its own.
    private static func tokens(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var offset = 0
        var index = line.startIndex
        while index < line.endIndex {
            let start = index
            let first = line[index]
            if isWord(first) {
                while index < line.endIndex, isWord(line[index]) { index = line.index(after: index) }
            } else if first.isWhitespace {
                while index < line.endIndex, line[index].isWhitespace { index = line.index(after: index) }
            } else {
                index = line.index(after: index)
            }
            let text = line[start..<index]
            let length = text.utf16.count
            tokens.append(Token(text: text, range: NSRange(location: offset, length: length)))
            offset += length
        }
        return tokens
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}

/// The editor gutter's git markers for one file: which lines were added or
/// modified since `HEAD`, and where lines were deleted, read from a diff
/// with no context lines (`GitDiff.arguments(mode: .head, …, contextLines: 0)`).
public enum GitLineChanges {
    public enum Kind: Equatable, Sendable {
        case added
        case modified
        /// Lines were removed just above this line.
        case deleted
    }

    /// 0-based lines of the new file with their kind.
    public static func markers(for file: GitDiff.File) -> [(line: Int, kind: Kind)] {
        var markers: [(Int, Kind)] = []
        for hunk in file.hunks {
            if hunk.newCount == 0 {
                // Deleted after line `newStart` (1-based): mark the next line.
                markers.append((max(0, hunk.newStart), .deleted))
            } else {
                let kind: Kind = hunk.oldCount == 0 ? .added : .modified
                for line in 0..<hunk.newCount { markers.append((hunk.newStart - 1 + line, kind)) }
            }
        }
        return markers
    }
}
