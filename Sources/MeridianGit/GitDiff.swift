import Foundation

/// A unified diff from `git diff --no-color --no-ext-diff`, parsed into
/// files, hunks and lines for the inline diff view and the editor's gutter
/// markers. It handles the parts of git's format that change what the view
/// shows: new, deleted, renamed and copied files, mode changes, binary
/// files and "\ No newline at end of file".
public struct GitDiff: Equatable, Sendable {
    /// One file's changes.
    public struct File: Equatable, Sendable {
        public enum Change: Equatable, Sendable {
            case modified
            case added
            case deleted
            case renamed
            case copied
        }

        /// Nil for an added file.
        public var oldPath: String?
        /// Nil for a deleted file.
        public var newPath: String?
        public var change: Change
        public var oldMode: String?
        public var newMode: String?
        /// For renames and copies, git's similarity percentage.
        public var similarity: Int?
        /// git printed "Binary files … differ": no hunks to show.
        public var isBinary: Bool
        public var hunks: [Hunk]

        public init(oldPath: String? = nil, newPath: String? = nil, change: Change = .modified,
                    oldMode: String? = nil, newMode: String? = nil, similarity: Int? = nil,
                    isBinary: Bool = false, hunks: [Hunk] = []) {
            self.oldPath = oldPath
            self.newPath = newPath
            self.change = change
            self.oldMode = oldMode
            self.newMode = newMode
            self.similarity = similarity
            self.isBinary = isBinary
            self.hunks = hunks
        }

        /// The path the view names the file by: the new one when there is one.
        public var path: String { newPath ?? oldPath ?? "" }

        /// Whether only the file's mode changed (`chmod +x`), with no text change.
        public var isModeChangeOnly: Bool {
            oldMode != nil && newMode != nil && oldMode != newMode && hunks.isEmpty && !isBinary
        }
    }

    /// One `@@ -a,b +c,d @@` block.
    public struct Hunk: Equatable, Sendable {
        public var oldStart: Int
        public var oldCount: Int
        public var newStart: Int
        public var newCount: Int
        /// The text after the second `@@`: git's guess at the enclosing
        /// function or block.
        public var section: String
        public var lines: [Line]

        public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, section: String = "", lines: [Line] = []) {
            self.oldStart = oldStart
            self.oldCount = oldCount
            self.newStart = newStart
            self.newCount = newCount
            self.section = section
            self.lines = lines
        }

        /// The header as git prints it.
        public var header: String {
            "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@" + (section.isEmpty ? "" : " " + section)
        }
    }

    /// One line of a hunk.
    public struct Line: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case context
            case added
            case removed
        }

        public var kind: Kind
        /// The text without its `+`, `-` or space prefix, or its newline.
        public var text: String
        /// 1-based line numbers in the old and new file; nil on the side
        /// the line isn't in.
        public var oldNumber: Int?
        public var newNumber: Int?
        /// The line has no newline at the end of the file.
        public var missingNewline: Bool

        public init(kind: Kind, text: String, oldNumber: Int? = nil, newNumber: Int? = nil, missingNewline: Bool = false) {
            self.kind = kind
            self.text = text
            self.oldNumber = oldNumber
            self.newNumber = newNumber
            self.missingNewline = missingNewline
        }
    }

    public var files: [File]

    public init(files: [File] = []) {
        self.files = files
    }

    // MARK: Arguments

    /// What the diff compares, the view's mode picker.
    public enum Mode: String, CaseIterable, Sendable {
        /// The work tree against the index: what `git add` would stage.
        case unstaged
        /// The index against `HEAD`: what the next commit holds.
        case staged
        /// The work tree against `HEAD`: both together.
        case head

        public var title: String {
            switch self {
            case .unstaged: "Unstaged"
            case .staged: "Staged"
            case .head: "vs HEAD"
            }
        }
    }

    /// Arguments for `git` that diff `paths` (from the top level) in `mode`.
    /// `contextLines` 0 gives only the changes, for gutter markers.
    public static func arguments(mode: Mode, paths: [String], contextLines: Int? = nil) -> [String] {
        var arguments = ["-c", "core.quotePath=false", "diff", "--no-color", "--no-ext-diff", "--find-renames"]
        if let contextLines { arguments.append("-U\(contextLines)") }
        switch mode {
        case .unstaged: break
        case .staged: arguments.append("--cached")
        case .head: arguments.append("HEAD")
        }
        return arguments + ["--"] + paths
    }

    /// Arguments that diff two files outside the index (an untracked file
    /// against nothing, or a buffer against the file on disk). git exits 1
    /// when they differ.
    public static func noIndexArguments(old: String, new: String) -> [String] {
        ["-c", "core.quotePath=false", "diff", "--no-color", "--no-ext-diff", "--no-index", "--", old, new]
    }

    // MARK: Parsing

    /// Parses git's unified diff. Text outside any file section is ignored.
    public static func parse(_ output: String) -> GitDiff {
        var files: [File] = []
        var file: File?
        var hunk: Hunk?
        var oldLine = 0
        var newLine = 0

        func closeHunk() {
            if let open = hunk { file?.hunks.append(open) }
            hunk = nil
        }
        func closeFile() {
            closeHunk()
            if let open = file { files.append(open) }
            file = nil
        }

        var lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() }

        for raw in lines {
            let line = raw.hasSuffix("\r") && hunk == nil ? raw.dropLast() : raw
            if line.hasPrefix("diff --git ") {
                closeFile()
                var new = File()
                if let (old, newPath) = splitGitHeader(String(line.dropFirst("diff --git ".count))) {
                    new.oldPath = old
                    new.newPath = newPath
                }
                file = new
                continue
            }
            guard file != nil else { continue }

            if var open = hunk {
                // Inside a hunk until its counts are used up.
                if let first = line.first, first == "\\" {
                    // "\ No newline at end of file" applies to the line before.
                    if !open.lines.isEmpty { open.lines[open.lines.count - 1].missingNewline = true }
                    hunk = open
                    continue
                }
                if line.hasPrefix("@@") {
                    closeHunk()
                } else if let first = line.first, first == " " || first == "+" || first == "-" {
                    let text = String(line.dropFirst())
                    switch first {
                    case "+":
                        open.lines.append(Line(kind: .added, text: text, newNumber: newLine))
                        newLine += 1
                    case "-":
                        open.lines.append(Line(kind: .removed, text: text, oldNumber: oldLine))
                        oldLine += 1
                    default:
                        open.lines.append(Line(kind: .context, text: text, oldNumber: oldLine, newNumber: newLine))
                        oldLine += 1
                        newLine += 1
                    }
                    hunk = open
                    continue
                } else if line.isEmpty {
                    // Some tools strip the space from empty context lines.
                    open.lines.append(Line(kind: .context, text: "", oldNumber: oldLine, newNumber: newLine))
                    oldLine += 1
                    newLine += 1
                    hunk = open
                    continue
                } else {
                    closeHunk()
                }
            }

            if line.hasPrefix("@@"), let parsed = parseHunkHeader(line) {
                hunk = parsed
                oldLine = parsed.oldStart
                newLine = parsed.newStart
            } else if line.hasPrefix("--- ") {
                let path = String(line.dropFirst(4))
                file?.oldPath = path == "/dev/null" ? nil : stripPrefix(unquote(path), "a/")
            } else if line.hasPrefix("+++ ") {
                let path = String(line.dropFirst(4))
                file?.newPath = path == "/dev/null" ? nil : stripPrefix(unquote(path), "b/")
            } else if line.hasPrefix("new file mode ") {
                file?.change = .added
                file?.newMode = String(line.dropFirst("new file mode ".count))
                file?.oldPath = nil
            } else if line.hasPrefix("deleted file mode ") {
                file?.change = .deleted
                file?.oldMode = String(line.dropFirst("deleted file mode ".count))
                file?.newPath = nil
            } else if line.hasPrefix("old mode ") {
                file?.oldMode = String(line.dropFirst("old mode ".count))
            } else if line.hasPrefix("new mode ") {
                file?.newMode = String(line.dropFirst("new mode ".count))
            } else if line.hasPrefix("rename from ") {
                file?.change = .renamed
                file?.oldPath = unquote(String(line.dropFirst("rename from ".count)))
            } else if line.hasPrefix("rename to ") {
                file?.change = .renamed
                file?.newPath = unquote(String(line.dropFirst("rename to ".count)))
            } else if line.hasPrefix("copy from ") {
                file?.change = .copied
                file?.oldPath = unquote(String(line.dropFirst("copy from ".count)))
            } else if line.hasPrefix("copy to ") {
                file?.change = .copied
                file?.newPath = unquote(String(line.dropFirst("copy to ".count)))
            } else if line.hasPrefix("similarity index ") {
                file?.similarity = Int(line.dropFirst("similarity index ".count).dropLast())
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                file?.isBinary = true
            }
        }
        closeFile()
        return GitDiff(files: files)
    }

    /// Reads `@@ -a,b +c,d @@ section`; a missing count means 1.
    static func parseHunkHeader(_ line: Substring) -> Hunk? {
        let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
        guard parts.count >= 4, parts[0] == "@@", parts[3] == "@@",
              let old = parseRange(parts[1].dropFirst()), let new = parseRange(parts[2].dropFirst())
        else { return nil }
        return Hunk(oldStart: old.start, oldCount: old.count, newStart: new.start, newCount: new.count,
                    section: parts.count > 4 ? String(parts[4]) : "")
    }

    private static func parseRange(_ text: Substring) -> (start: Int, count: Int)? {
        let pieces = text.split(separator: ",", omittingEmptySubsequences: false)
        guard let start = Int(pieces[0]) else { return nil }
        if pieces.count > 1 {
            guard let count = Int(pieces[1]) else { return nil }
            return (start, count)
        }
        return (start, 1)
    }

    /// The two paths in `a/<old> b/<new>`. Paths may contain spaces, so
    /// for an unquoted header the split is the one where both sides name
    /// the same file (true unless renamed, when the `rename` lines and
    /// `---`/`+++` lines give the paths anyway).
    static func splitGitHeader(_ text: String) -> (String, String)? {
        if text.hasPrefix("\"") {
            // Quoted: "a/x y" "b/x y", or one side quoted.
            guard let (first, rest) = takeQuoted(text) else { return nil }
            let second = rest.trimmingCharacters(in: .whitespaces)
            return (stripPrefix(first, "a/"), stripPrefix(unquote(second), "b/"))
        }
        guard text.hasPrefix("a/") else { return nil }
        let body = text.dropFirst(2)
        // a/P b/P: the middle " b/" where both halves are equal.
        let total = body.count
        if total % 2 == 1 {
            let half = (total - 3) / 2
            let left = body.prefix(half)
            let middle = body.dropFirst(half).prefix(3)
            let right = body.suffix(half)
            if middle == " b/" && left == right { return (String(left), String(right)) }
        }
        guard let range = body.range(of: " b/") else { return nil }
        return (String(body[..<range.lowerBound]), String(body[range.upperBound...]))
    }

    private static func takeQuoted(_ text: String) -> (String, Substring)? {
        var escaped = false
        var index = text.index(after: text.startIndex)
        while index < text.endIndex {
            let character = text[index]
            if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" {
                let quoted = String(text[...index])
                return (unquote(quoted), text[text.index(after: index)...])
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func stripPrefix(_ path: String, _ prefix: String) -> String {
        path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// Undoes git's C-style quoting of unusual paths ("a\\tb", octal
    /// escapes for UTF-8 bytes). Unquoted text comes back as it is.
    static func unquote(_ text: String) -> String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return text }
        var bytes: [UInt8] = []
        let inner = Array(text.utf8.dropFirst().dropLast())
        var index = 0
        while index < inner.count {
            let byte = inner[index]
            guard byte == UInt8(ascii: "\\"), index + 1 < inner.count else {
                bytes.append(byte)
                index += 1
                continue
            }
            let next = inner[index + 1]
            switch next {
            case UInt8(ascii: "n"): bytes.append(0x0A); index += 2
            case UInt8(ascii: "t"): bytes.append(0x09); index += 2
            case UInt8(ascii: "r"): bytes.append(0x0D); index += 2
            case UInt8(ascii: "\""), UInt8(ascii: "\\"): bytes.append(next); index += 2
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                var value = 0
                var digits = 0
                var cursor = index + 1
                while digits < 3, cursor < inner.count, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(inner[cursor]) {
                    value = value * 8 + Int(inner[cursor] - UInt8(ascii: "0"))
                    digits += 1
                    cursor += 1
                }
                bytes.append(UInt8(truncatingIfNeeded: value))
                index = cursor
            default:
                bytes.append(next)
                index += 2
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
