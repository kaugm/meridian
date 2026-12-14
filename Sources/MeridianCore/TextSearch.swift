import Foundation

/// Searching the text of the project's files, for the Text scope of the
/// title bar's search field (ADR 0015).
///
/// The app hands it the files the Files filter already knows (`FileIndex`,
/// with the window's hidden and exclude rules applied), so both scopes see
/// the same project. Each file is read off the main actor, skipped when it
/// is large or binary, and matched line by line. Plain text and regular
/// expressions both go through `NSRegularExpression`, so the two behave
/// the same apart from escaping. The search stops at `matchLimit` matches:
/// the results are for jumping to a place, not for reporting every hit.
///
/// Replace (ADR 0027) works line by line too, so it changes exactly what
/// the search found: a match never spans lines, and empty matches are
/// skipped in both.
public enum TextSearch {
    /// Matches shown at most; the result says when there were more.
    public static let matchLimit = 1_000
    /// Files over this size are skipped: they are logs and dumps, not
    /// sources, and reading them would stall the search.
    public static let maxFileSize = 2 * 1024 * 1024
    /// How much of a matching line the result keeps, in UTF-16 units.
    public static let previewLength = 200

    /// What to look for.
    public struct Query: Equatable, Sendable {
        public var text: String
        public var caseSensitive: Bool
        public var isRegex: Bool

        public init(text: String, caseSensitive: Bool = false, isRegex: Bool = false) {
            self.text = text
            self.caseSensitive = caseSensitive
            self.isRegex = isRegex
        }

        /// The expression the query compiles to; throws for a malformed
        /// regular expression.
        public func expression() throws -> NSRegularExpression {
            let pattern = isRegex ? text : NSRegularExpression.escapedPattern(for: text)
            return try NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
        }

        /// The template a replacement string compiles to: as typed for a
        /// regular expression, so `$1` inserts a capture group, and
        /// escaped for plain text, so `$` and `\` stay literal.
        public func template(for replacement: String) -> String {
            isRegex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
        }
    }

    /// One matching line.
    public struct Match: Hashable, Sendable {
        /// 1-based line number.
        public let line: Int
        /// 1-based column of the first match, in UTF-16 units, as
        /// `CodeEditorView.goTo(line:column:)` expects.
        public let column: Int
        /// The line with leading whitespace removed, cut to `previewLength`.
        public let preview: String
        /// Where the matches are in `preview`, as UTF-16 offsets.
        public let ranges: [Range<Int>]

        public init(line: Int, column: Int, preview: String, ranges: [Range<Int>]) {
            self.line = line
            self.column = column
            self.preview = preview
            self.ranges = ranges
        }
    }

    /// The matching lines of one file.
    public struct FileMatches: Identifiable, Hashable, Sendable {
        public var id: String { path }
        /// Relative to the project.
        public let path: String
        public let matches: [Match]
    }

    /// A finished search.
    public struct Result: Sendable {
        public let files: [FileMatches]
        /// Matches found, at most `matchLimit`.
        public let matchCount: Int
        /// Whether the search stopped at `matchLimit`.
        public let isTruncated: Bool
    }

    /// Matches `expression` against each line of `text`. Stops once
    /// `limit` lines matched.
    public static func matches(in text: String, expression: NSRegularExpression, limit: Int = .max) -> [Match] {
        var result: [Match] = []
        var lineNumber = 0
        text.enumerateLines { line, stop in
            lineNumber += 1
            let ns = line as NSString
            let found = expression.matches(in: line, range: NSRange(location: 0, length: ns.length))
                .map(\.range)
                .filter { $0.length > 0 }
            guard let first = found.first else { return }
            // Drop leading whitespace so indented lines line up in the list.
            var trim = 0
            while trim < ns.length, let scalar = UnicodeScalar(ns.character(at: trim)),
                  CharacterSet.whitespaces.contains(scalar) { trim += 1 }
            let end = min(ns.length, trim + previewLength)
            let preview = ns.substring(with: NSRange(location: trim, length: end - trim))
            let ranges = found.compactMap { range -> Range<Int>? in
                let lower = max(range.location, trim) - trim
                let upper = min(range.location + range.length, end) - trim
                return lower < upper ? lower..<upper : nil
            }
            result.append(Match(line: lineNumber, column: first.location + 1, preview: preview, ranges: ranges))
            if result.count >= limit { stop = true }
        }
        return result
    }

    /// Whether `data` looks binary: a NUL byte in its first 8 KB, git's test.
    public static func isBinary(_ data: Data) -> Bool {
        data.prefix(8_000).contains(0)
    }

    /// Searches `paths` (relative to `root`) in order. Call it off the main
    /// actor; it checks for cancellation between files. `overrides` holds
    /// the text of files with unsaved edits in the editor, by path, which
    /// is searched in place of what is on disk, so the list matches what
    /// a replace would change.
    public static func run(root: URL, paths: [String], query: Query,
                           overrides: [String: String] = [:]) throws -> Result {
        let expression = try query.expression()
        var files: [FileMatches] = []
        var count = 0
        for path in paths {
            if Task.isCancelled || count >= matchLimit { break }
            let text: String
            if let override = overrides[path] {
                text = override
            } else {
                guard let data = readSearchable(root.appendingPathComponent(path)) else { continue }
                text = String(decoding: data, as: UTF8.self)
            }
            let found = matches(in: text, expression: expression, limit: matchLimit - count)
            guard !found.isEmpty else { continue }
            files.append(FileMatches(path: path, matches: found))
            count += found.count
        }
        return Result(files: files, matchCount: count, isTruncated: count >= matchLimit)
    }

    /// A file's bytes when the search reads it: nil when it is missing,
    /// over `maxFileSize` or binary. Replace uses the same test, so it
    /// never writes a file the search wouldn't list.
    public static func readSearchable(_ url: URL) -> Data? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= maxFileSize,
              let data = try? Data(contentsOf: url),
              !isBinary(data) else { return nil }
        return data
    }

    // MARK: Replacing

    /// Replaces every non-empty match of `expression` in `text` with
    /// `template` (see `Query.template(for:)`), line by line, as the search
    /// matches. With `line` (1-based), only that line changes: a result
    /// row's replace button. Lines are split on `\n`; the editor and
    /// `TextFile` both hand over text with `\n` endings. Returns the new
    /// text and how many matches were replaced.
    public static func replace(in text: String, expression: NSRegularExpression, template: String,
                               line: Int? = nil) -> (text: String, count: Int) {
        var lines = text.components(separatedBy: "\n")
        var count = 0
        let indices = line.map { $0 >= 1 && $0 <= lines.count ? [$0 - 1] : [] } ?? Array(lines.indices)
        for index in indices {
            let (replaced, found) = replace(line: lines[index], expression: expression, template: template)
            guard found > 0 else { continue }
            lines[index] = replaced
            count += found
        }
        return count == 0 ? (text, 0) : (lines.joined(separator: "\n"), count)
    }

    /// One line's replacements, each match's template expanded against it.
    private static func replace(line: String, expression: NSRegularExpression,
                                template: String) -> (String, Int) {
        let ns = line as NSString
        let found = expression.matches(in: line, range: NSRange(location: 0, length: ns.length))
            .filter { $0.range.length > 0 }
        guard !found.isEmpty else { return (line, 0) }
        let result = NSMutableString()
        var cursor = 0
        for match in found {
            result.append(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            result.append(expression.replacementString(for: match, in: line, offset: 0, template: template))
            cursor = NSMaxRange(match.range)
        }
        result.append(ns.substring(from: cursor))
        return (result as String, found.count)
    }

    /// A result row's text while the replace row is open: the preview cut
    /// into plain runs and matches, each match with what it would become,
    /// so the list shows the change before it is made. Matches are found
    /// again in the preview, so one cut off by `previewLength` shows as
    /// far as it goes.
    public struct PreviewSegment: Equatable, Sendable {
        public let text: String
        /// What the match becomes; nil for text between matches.
        public let replacement: String?
    }

    public static func replacementPreview(of preview: String, expression: NSRegularExpression,
                                          template: String) -> [PreviewSegment] {
        let ns = preview as NSString
        var segments: [PreviewSegment] = []
        var cursor = 0
        for match in expression.matches(in: preview, range: NSRange(location: 0, length: ns.length))
        where match.range.length > 0 {
            if match.range.location > cursor {
                segments.append(PreviewSegment(
                    text: ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)),
                    replacement: nil))
            }
            segments.append(PreviewSegment(
                text: ns.substring(with: match.range),
                replacement: expression.replacementString(for: match, in: preview, offset: 0, template: template)))
            cursor = NSMaxRange(match.range)
        }
        if cursor < ns.length { segments.append(PreviewSegment(text: ns.substring(from: cursor), replacement: nil)) }
        return segments
    }
}
