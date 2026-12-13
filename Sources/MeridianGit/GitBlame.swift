import Foundation

/// Who last changed each line of a file, parsed from `git blame --porcelain`,
/// so the status bar can say who last edited the caret's line, as VS Code
/// does. The app runs `git` through `Exec` (ADR 0004); this type only builds
/// the arguments and reads the output, so it stays testable without a
/// repository.
public struct GitBlame: Equatable, Sendable {
    /// The commit that last touched a line.
    public struct Commit: Equatable, Sendable {
        /// The full object name; all zeros for lines not committed yet.
        public let hash: String
        public let author: String
        /// The author's address, without the angle brackets.
        public let authorMail: String
        public let authorTime: Date
        /// The first line of the commit message.
        public let summary: String

        /// Whether the line differs from `HEAD` (edited and not committed,
        /// or unsaved): git reports such lines against the all-zero hash.
        public var isUncommitted: Bool { hash.allSatisfy { $0 == "0" } }

        /// The abbreviated hash, as `git log --oneline` shows it.
        public var shortHash: String { String(hash.prefix(7)) }

        public init(hash: String, author: String, authorMail: String, authorTime: Date, summary: String) {
            self.hash = hash
            self.author = author
            self.authorMail = authorMail
            self.authorTime = authorTime
            self.summary = summary
        }
    }

    /// One commit per line of the file, in order (index 0 is line 1).
    public let lines: [Commit]

    public init(lines: [Commit]) {
        self.lines = lines
    }

    /// The commit for 1-based `line`; nil past the end of the blamed text
    /// (a line typed since the blame ran, say).
    public func commit(atLine line: Int) -> Commit? {
        lines.indices.contains(line - 1) ? lines[line - 1] : nil
    }

    /// Arguments for `git` that blame `fileName`, run in the file's folder.
    /// With `fromStandardInput` git blames the text it is given on standard
    /// input instead of the file on disk, so an unsaved buffer gets the
    /// right line numbers (its edited lines come back uncommitted).
    public static func arguments(fileName: String, fromStandardInput: Bool) -> [String] {
        ["blame", "--porcelain"] + (fromStandardInput ? ["--contents", "-"] : []) + ["--", fileName]
    }

    /// Parses `git blame --porcelain` output. Each line of the file comes as
    /// a header (`<hash> <original line> <final line> [<group size>]`), then
    /// the commit's fields the first time that commit appears, then the
    /// line's text after a tab. Nil if the output is not porcelain blame.
    public static func parse(_ output: String) -> GitBlame? {
        struct Fields {
            var author = ""
            var mail = ""
            var time: TimeInterval = 0
            var summary = ""
        }
        var fields: [String: Fields] = [:]
        var byLine: [Int: String] = [:]
        var current: String?
        var currentLine = 0

        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if rawLine.hasPrefix("\t") {
                // The line's text closes the entry.
                if let current { byLine[currentLine] = current }
                current = nil
                continue
            }
            if current == nil {
                let parts = rawLine.split(separator: " ")
                guard parts.count >= 3, parts[0].count >= 40, parts[0].allSatisfy(\.isHexDigit),
                      let final = Int(parts[2]) else {
                    if rawLine.isEmpty { continue }
                    return nil
                }
                let hash = String(parts[0])
                if fields[hash] == nil { fields[hash] = Fields() }
                current = hash
                currentLine = final
                continue
            }
            guard let hash = current else { continue }
            let (key, value) = Self.split(rawLine)
            switch key {
            case "author": fields[hash]?.author = value
            case "author-mail": fields[hash]?.mail = value.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            case "author-time": fields[hash]?.time = TimeInterval(value) ?? 0
            case "summary": fields[hash]?.summary = value
            default: break
            }
        }

        // An empty file blames to no lines; other output without entries is not blame.
        guard let last = byLine.keys.max() else { return output.isEmpty ? GitBlame(lines: []) : nil }
        var lines: [Commit] = []
        lines.reserveCapacity(last)
        for line in 1...last {
            guard let hash = byLine[line], let f = fields[hash] else { return nil }
            lines.append(Commit(hash: hash, author: f.author, authorMail: f.mail,
                                authorTime: Date(timeIntervalSince1970: f.time), summary: f.summary))
        }
        return GitBlame(lines: lines)
    }

    /// Splits `key value` at the first space.
    private static func split(_ line: Substring) -> (Substring, String) {
        guard let space = line.firstIndex(of: " ") else { return (line, "") }
        return (line[..<space], String(line[line.index(after: space)...]))
    }
}
