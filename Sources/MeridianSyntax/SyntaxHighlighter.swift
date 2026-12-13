import Foundation
import SwiftTreeSitter

/// A coloured span: where it is (UTF-16, like `NSString`) and what it is.
public struct SyntaxHighlight: Equatable, Sendable {
    public let range: NSRange
    public let role: SyntaxRole

    public init(range: NSRange, role: SyntaxRole) {
        self.range = range
        self.role = role
    }
}

/// One edit to the text, in UTF-16 offsets, with the line/column points
/// tree-sitter needs to move the old tree's nodes. The editor knows the
/// line starts before and after the change, so it supplies the points.
public struct SyntaxEdit: Equatable, Sendable {
    /// A line (0-based) and a column in UTF-16 units.
    public struct Position: Equatable, Sendable {
        public let line: Int
        public let column: Int
        public init(line: Int, column: Int) {
            self.line = line
            self.column = column
        }
    }

    public let location: Int
    public let oldLength: Int
    public let newLength: Int
    public let start: Position
    public let oldEnd: Position
    public let newEnd: Position

    public init(location: Int, oldLength: Int, newLength: Int, start: Position, oldEnd: Position, newEnd: Position) {
        self.location = location
        self.oldLength = oldLength
        self.newLength = newLength
        self.start = start
        self.oldEnd = oldEnd
        self.newEnd = newEnd
    }

    /// tree-sitter counts bytes; the text is fed to it as UTF-16, two bytes a unit.
    var inputEdit: InputEdit {
        InputEdit(startByte: location * 2, oldEndByte: (location + oldLength) * 2,
                  newEndByte: (location + newLength) * 2,
                  startPoint: Point(row: start.line, column: start.column * 2),
                  oldEndPoint: Point(row: oldEnd.line, column: oldEnd.column * 2),
                  newEndPoint: Point(row: newEnd.line, column: newEnd.column * 2))
    }
}

/// Keeps a syntax tree for one buffer's text and answers "what colours go
/// where" for any range (ADR 0003, Phase 04).
///
/// Edits reparse incrementally, on the main actor: tree-sitter reuses the
/// unchanged parts of the old tree, so even a 5 MB file reparses in a few
/// milliseconds. Only the first parse of a large text runs in the
/// background (on a copy of the text); until it lands there are no colours,
/// and if the text changed meanwhile it parses again. The editor asks for
/// colours only for the lines it is about to draw.
@MainActor
public final class SyntaxHighlighter {
    /// Texts up to this many UTF-16 units are parsed on the spot when set,
    /// so a file opens already coloured.
    nonisolated static let synchronousLimit = 256 * 1024

    public let language: SyntaxLanguage
    /// The text ranges whose colours may have changed; nil means all.
    public var onChange: ((NSRange?) -> Void)?

    private let parser = Parser()
    private var tree: Tree?
    /// The live text (the editor's storage string), read during parses.
    private var text: NSString = ""
    /// Bumped by every change, so a background parse knows if it is stale.
    private var version = 0
    private var isParsingInBackground = false

    public init(language: SyntaxLanguage) {
        self.language = language
        try? parser.setLanguage(language.grammar)
    }

    // MARK: Text

    /// The text was replaced wholesale (a file loaded or reverted).
    public func setText(_ text: NSString) {
        self.text = text
        version += 1
        tree = nil
        if text.length <= Self.synchronousLimit {
            tree = parser.parse(tree: nil as Tree?, readBlock: Self.reader(for: text))?.copy()
            onChange?(nil)
        } else {
            parseInBackground()
        }
    }

    /// The text changed in one place; `text` is the text after the edit.
    public func apply(_ edit: SyntaxEdit, to text: NSString) {
        self.text = text
        version += 1
        guard let old = tree?.edit(edit.inputEdit) else {
            // No tree yet: the background parse in flight will notice the
            // new version and start over.
            if !isParsingInBackground { setText(text) }
            return
        }
        guard let new = parser.parse(tree: old, readBlock: Self.reader(for: text))?.copy() else { return }
        tree = new
        var changed = NSRange(location: edit.location, length: edit.newLength)
        for range in new.changedRanges(from: old) {
            let start = Int(range.bytes.lowerBound) / 2
            let end = Int(range.bytes.upperBound) / 2
            changed = NSUnionRange(changed, NSRange(location: start, length: max(0, end - start)))
        }
        onChange?(changed)
    }

    // MARK: Highlights

    /// The highlights overlapping `range`, clipped to it, in the order to
    /// apply them: outer spans first, and for the same span the later query
    /// pattern last, so applying each over the previous gives the inner or
    /// later one.
    public func highlights(in range: NSRange) -> [SyntaxHighlight] {
        guard let tree, let root = tree.rootNode, let query = language.highlightsQuery,
              range.length > 0, NSMaxRange(range) <= text.length else { return [] }
        let text = self.text
        let cursor = query.execute(node: root, in: tree)
        cursor.setRange(range)
        let context = Predicate.Context(textProvider: { range, _ in
            NSMaxRange(range) <= text.length ? text.substring(with: range) : nil
        })
        var found: [(range: NSRange, role: SyntaxRole, pattern: Int)] = []
        for match in cursor.resolve(with: context) {
            for capture in match.captures {
                guard let name = capture.name, let role = SyntaxRole(captureName: name) else { continue }
                let clipped = NSIntersectionRange(capture.range, range)
                guard clipped.length > 0 else { continue }
                found.append((capture.range, role, capture.patternIndex))
            }
        }
        found.sort { a, b in
            a.range.length != b.range.length ? a.range.length > b.range.length : a.pattern < b.pattern
        }
        return found.map { SyntaxHighlight(range: NSIntersectionRange($0.range, range), role: $0.role) }
    }

    // MARK: Parsing

    /// Parses a copy of the text off the main actor, then installs the tree
    /// if nothing changed meanwhile, or starts over if something did.
    private func parseInBackground() {
        isParsingInBackground = true
        let snapshot = TextSnapshot(text.copy() as! NSString)
        let version = self.version
        let language = self.language
        Task.detached(priority: .userInitiated) { [weak self] in
            let parser = Parser()
            try? parser.setLanguage(language.grammar)
            let tree = parser.parse(tree: nil as Tree?, readBlock: Self.reader(for: snapshot.text))?.copy()
            await self?.finishBackgroundParse(tree, version: version)
        }
    }

    private func finishBackgroundParse(_ tree: Tree?, version: Int) {
        isParsingInBackground = false
        if version == self.version {
            self.tree = tree
            onChange?(nil)
        } else {
            parseInBackground()
        }
    }

    /// Feeds tree-sitter the text in UTF-16 chunks straight from the
    /// `NSString`, without copying the whole text into a Swift string.
    nonisolated static func reader(for text: NSString) -> Parser.ReadBlock {
        { byteOffset, _ in
            let location = byteOffset / 2
            let length = text.length
            guard location < length else { return nil }
            var count = min(4096, length - location)
            var buffer = [unichar](repeating: 0, count: count)
            text.getCharacters(&buffer, range: NSRange(location: location, length: count))
            // Never end a chunk between the halves of a surrogate pair.
            if count > 1, UTF16.isLeadSurrogate(buffer[count - 1]), location + count < length { count -= 1 }
            return buffer.withUnsafeBytes { Data($0.prefix(count * 2)) }
        }
    }
}

/// An immutable copy of the text, handed to a background parse.
private struct TextSnapshot: @unchecked Sendable {
    let text: NSString
    init(_ text: NSString) { self.text = text }
}
