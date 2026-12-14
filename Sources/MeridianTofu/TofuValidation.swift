import Foundation
import MeridianCore

/// The result of `tofu validate -json` (Phase 11): whether the root's
/// configuration is valid, and its diagnostics, turned into the
/// `Diagnostic`s the editor and the Problems popup show (ADR 0026).
public struct TofuValidation: Sendable {
    /// One diagnostic as tofu reports it.
    public struct Entry: Hashable, Sendable {
        public struct Position: Hashable, Sendable {
            /// 1-based.
            public let line: Int
            /// 1-based, counted in characters (HCL counts grapheme clusters).
            public let column: Int
        }

        public let severity: Diagnostic.Severity
        public let summary: String
        public let detail: String
        /// Relative to the root, as tofu prints it; nil for diagnostics
        /// about the configuration as a whole (a provider requirement).
        public let filename: String?
        public let start: Position?
        public let end: Position?

        /// The summary and, when there is one, the detail on one line.
        public var message: String {
            let detail = detail.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            return detail.isEmpty ? summary : summary + ": " + detail
        }
    }

    public let isValid: Bool
    public let entries: [Entry]

    public var errorCount: Int { entries.count { $0.severity == .error } }
    public var warningCount: Int { entries.count { $0.severity == .warning } }

    public init(isValid: Bool, entries: [Entry]) {
        self.isValid = isValid
        self.entries = entries
    }

    /// Parses `tofu validate -json` output; nil when it isn't that.
    public init?(json data: Data) {
        guard let value = try? TofuValue(data: data), let valid = value["valid"],
              case .bool(let isValid) = valid else { return nil }
        self.isValid = isValid
        entries = (value["diagnostics"]?.array ?? []).map { item in
            func position(_ key: String) -> Entry.Position? {
                guard let point = item["range"]?[key],
                      let line = point["line"].flatMap({ Int(number: $0) }),
                      let column = point["column"].flatMap({ Int(number: $0) }) else { return nil }
                return Entry.Position(line: line, column: column)
            }
            return Entry(severity: item["severity"]?.string == "warning" ? .warning : .error,
                         summary: item["summary"]?.string ?? "Problem",
                         detail: item["detail"]?.string ?? "",
                         filename: item["range"]?["filename"]?.string,
                         start: position("start"), end: position("end"))
        }
    }

    // MARK: Diagnostics

    /// The diagnostics by file, the file a URL. Columns become UTF-16
    /// units, as the editor counts them, using `lineText` (the file's
    /// line, 1-based, or nil when unknown, which keeps tofu's column).
    /// Diagnostics without a place go to `fallback` (the root's first
    /// configuration file) at line 1, so they still show and open.
    public func diagnostics(root: URL, fallback: URL?,
                            lineText: (URL, Int) -> String?) -> [URL: [Diagnostic]] {
        var result: [URL: [Diagnostic]] = [:]
        for entry in entries {
            guard let file = entry.filename.map({ root.appendingPathComponent($0).standardizedFileURL }) ?? fallback
            else { continue }
            var line = 1, column = 1, length = 0
            if let start = entry.start {
                line = start.line
                let text = lineText(file, start.line)
                column = Self.utf16Column(start.column, in: text)
                if let end = entry.end, end.line == start.line {
                    length = max(0, Self.utf16Column(end.column, in: text) - column)
                } else if let text {
                    length = max(0, text.utf16.count - column + 1)
                }
            }
            result[file, default: []].append(Diagnostic(severity: entry.severity, message: entry.message,
                                                        line: line, column: column, length: length, source: "tofu"))
        }
        return result
    }

    /// A 1-based character column as a 1-based UTF-16 column in `line`.
    static func utf16Column(_ column: Int, in line: String?) -> Int {
        guard let line, column > 1 else { return max(1, column) }
        let prefix = line.prefix(column - 1)
        return prefix.utf16.count + 1 + max(0, column - 1 - prefix.count)
    }
}

extension Int {
    /// An integer from a JSON number.
    init?(number value: TofuValue) {
        guard case .number(let text) = value, let int = Int(text) else { return nil }
        self = int
    }
}

/// The result of `tofu fmt -check -diff -recursive` (Phase 11): each file
/// that isn't formatted, with the change formatting would make as a
/// git-style unified diff, so the app's diff view shows it as it shows a
/// Git change.
public struct TofuFmtCheck: Sendable {
    public struct File: Hashable, Identifiable, Sendable {
        /// Relative to the root, as tofu printed it.
        public let path: String
        /// `diff --git a/… b/…` followed by tofu's hunks.
        public let diff: String
        public var id: String { path }
    }

    public let files: [File]

    public var isFormatted: Bool { files.isEmpty }

    public init(files: [File]) {
        self.files = files
    }

    /// Reads tofu's output: a file's name on a line of its own, then (with
    /// `-diff`) `--- old/<path>`, `+++ new/<path>` and the hunks, whose
    /// line counts say where each ends.
    public init(output: String) {
        var files: [File] = []
        var path: String?
        var diff = ""
        var remainingOld = 0
        var remainingNew = 0

        func close() {
            if let path { files.append(File(path: path, diff: diff)) }
            path = nil
            diff = ""
        }

        var lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        for line in lines {
            if remainingOld > 0 || remainingNew > 0 {
                diff += line + "\n"
                switch line.first {
                case "-": remainingOld -= 1
                case "+": remainingNew -= 1
                case "\\": break
                default: remainingOld -= 1; remainingNew -= 1
                }
                continue
            }
            if line.hasPrefix("--- old/") || line.hasPrefix("--- ") && path != nil && diff.isEmpty {
                let name = line.hasPrefix("--- old/") ? String(line.dropFirst(8)) : String(line.dropFirst(4))
                diff += "diff --git a/\(name) b/\(name)\n--- a/\(name)\n"
            } else if line.hasPrefix("+++ new/") {
                diff += "+++ b/" + line.dropFirst(8) + "\n"
            } else if line.hasPrefix("+++ ") && path != nil {
                diff += "+++ b/" + line.dropFirst(4) + "\n"
            } else if line.hasPrefix("@@"), let counts = Self.hunkCounts(line) {
                diff += line + "\n"
                (remainingOld, remainingNew) = counts
            } else if !line.isEmpty {
                close()
                path = line
            }
        }
        close()
        self.files = files
    }

    /// The old and new line counts of a hunk header (`@@ -3,7 +3,7 @@`).
    static func hunkCounts(_ header: String) -> (Int, Int)? {
        let parts = header.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        func count(_ part: Substring) -> Int? {
            let range = part.dropFirst().split(separator: ",")
            return range.count > 1 ? Int(range[1]) : 1
        }
        guard let old = count(parts[1]), let new = count(parts[2]) else { return nil }
        return (old, new)
    }
}
