import MeridianCore

/// How a linter counts columns. `Diagnostic` wants UTF-16 units (what the
/// editor works in), but only JavaScript tools count that way; Python and
/// Go tools count Unicode characters, and the Swift compiler bytes. On ASCII lines they agree, which is
/// why getting this wrong shows up only on lines with accents or emoji.
enum ColumnUnit {
    /// UTF-16 code units: ESLint (JavaScript string indices), SwiftLint
    /// (NSString offsets).
    case utf16
    /// UTF-8 bytes: the Swift compiler.
    case utf8
    /// Unicode scalars: ruff, yamllint (Python `str` indices), TFLint (HCL).
    case scalars
}

/// Converts a linter's line/column positions into `Diagnostic`s over the
/// exact text that was linted.
///
/// Positions are clamped to the text, so a report that is slightly off
/// (a column past the end of a line, a line past the end of the file)
/// still lands somewhere sensible instead of being dropped.
struct LintPositions {
    private let lines: [Substring]

    init(_ text: String) {
        // "\r\n" is one Character in Swift, so it has to be named.
        lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
    }

    /// A diagnostic at a 1-based `line` and `column` counted in `unit`,
    /// underlined to `endLine`/`endColumn` (exclusive) when the linter gives
    /// an end. An end on a later line underlines to the end of the first
    /// line, since the editor's squiggles are drawn one line at a time.
    func diagnostic(
        _ severity: Diagnostic.Severity, _ message: String, source: String,
        line: Int, column: Int, endLine: Int? = nil, endColumn: Int? = nil, unit: ColumnUnit
    ) -> Diagnostic {
        let line = clampedLine(line)
        let start = utf16Column(line: line, column: column, unit: unit)
        var length = 0
        if let endLine, let endColumn {
            if endLine == line {
                length = max(0, utf16Column(line: line, column: endColumn, unit: unit) - start)
            } else if endLine > line {
                length = max(0, lineLength(line) + 1 - start)
            }
        }
        return Diagnostic(severity: severity, message: message, line: line, column: start, length: length, source: source)
    }

    // MARK: Conversion

    private func clampedLine(_ line: Int) -> Int {
        min(max(line, 1), max(lines.count, 1))
    }

    /// The UTF-16 length of a line, without its line break.
    private func lineLength(_ line: Int) -> Int {
        line <= lines.count ? lines[line - 1].utf16.count : 0
    }

    /// The 1-based UTF-16 column of a 1-based `column` in `unit`, at most
    /// one past the end of the line.
    func utf16Column(line: Int, column: Int, unit: ColumnUnit) -> Int {
        let line = clampedLine(line)
        let limit = lineLength(line) + 1
        let column = max(column, 1)
        switch unit {
        case .utf16:
            return min(column, limit)
        case .scalars, .utf8:
            guard line <= lines.count else { return 1 }
            var units = 0
            var position = 0
            for scalar in lines[line - 1].unicodeScalars {
                if position >= column - 1 { break }
                position += unit == .utf8 ? scalar.utf8.count : 1
                units += scalar.utf16.count
            }
            return min(units + 1, limit)
        }
    }
}
