import Foundation

/// One problem found in a file: a YAML or JSON syntax error (Phase 08), and
/// later a `tofu validate` result (Phase 11).
///
/// It lives in Core because every checker produces it and the app shows it
/// the same way whatever found it: a gutter mark and an underline in the
/// editor, a row in the status bar's Problems popup, and a jump to the
/// place. Positions are what the editor works in: 1-based lines and
/// 1-based columns counted in UTF-16 units, so they need no conversion to
/// put the caret there.
public struct Diagnostic: Hashable, Sendable {
    public enum Severity: Int, Comparable, Sendable {
        case error
        case warning

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var severity: Severity
    /// A plain sentence: "Expected ',' or '}' after property value".
    public var message: String
    /// 1-based.
    public var line: Int
    /// 1-based, in UTF-16 units.
    public var column: Int
    /// How many UTF-16 units to underline from `column`; 0 marks a point
    /// (the editor underlines one character there).
    public var length: Int
    /// What found it, for the Problems popup: "JSON", "YAML", "tofu".
    public var source: String

    public init(severity: Severity, message: String, line: Int, column: Int, length: Int = 0, source: String) {
        self.severity = severity
        self.message = message
        self.line = line
        self.column = column
        self.length = length
        self.source = source
    }

    /// By position, errors before warnings at the same place: the order of
    /// the Problems popup and of Next Problem.
    public static func ordered(_ diagnostics: [Diagnostic]) -> [Diagnostic] {
        diagnostics.sorted { ($0.line, $0.column, $0.severity) < ($1.line, $1.column, $1.severity) }
    }
}
