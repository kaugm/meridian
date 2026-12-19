import Foundation
import MeridianCore

/// One parser per linter report format. Each reads only the fields it
/// needs, so new fields in a tool's output don't break it, and appends the
/// rule to the message ("… (F401)") so a problem can be looked up or
/// silenced.
enum LintReports {
    // MARK: ruff

    private struct RuffMessage: Decodable {
        struct Position: Decodable {
            let row: Int
            let column: Int
        }

        let code: String?
        let message: String
        let location: Position
        let end_location: Position?
    }

    /// `ruff check --output-format json`: an array of messages. Ruff has no
    /// severities; a syntax error (no code, or `invalid-syntax`) is an
    /// error, every rule is a warning.
    static func ruff(_ data: Data, _ positions: LintPositions, source: String) throws -> [Diagnostic] {
        try JSONDecoder().decode([RuffMessage].self, from: data).map { item in
            let isSyntax = item.code == nil || item.code == "invalid-syntax" || item.message.hasPrefix("SyntaxError")
            return positions.diagnostic(
                isSyntax ? .error : .warning, labelled(item.message, item.code), source: source,
                line: item.location.row, column: item.location.column,
                endLine: item.end_location?.row, endColumn: item.end_location?.column, unit: .scalars)
        }
    }

    // MARK: ESLint

    private struct ESLintFile: Decodable {
        struct Message: Decodable {
            let ruleId: String?
            let severity: Int
            let message: String
            let line: Int?
            let column: Int?
            let endLine: Int?
            let endColumn: Int?
        }

        let messages: [Message]
    }

    /// `eslint --format json`: one entry per file, each with messages of
    /// severity 1 (warning) or 2 (error). A file the config ignores gets a
    /// single "File ignored" warning, which is dropped: ignoring it is the
    /// project's choice, not a problem in the file.
    static func eslint(_ data: Data, _ positions: LintPositions, source: String) throws -> [Diagnostic] {
        try JSONDecoder().decode([ESLintFile].self, from: data).flatMap(\.messages).compactMap { item in
            if item.ruleId == nil, item.message.hasPrefix("File ignored") { return nil }
            return positions.diagnostic(
                item.severity >= 2 ? .error : .warning, labelled(item.message, item.ruleId), source: source,
                line: item.line ?? 1, column: item.column ?? 1,
                endLine: item.endLine, endColumn: item.endColumn, unit: .utf16)
        }
    }

    // MARK: yamllint

    /// `yamllint --format parsable`: one problem per line. Syntax errors
    /// are dropped: Meridian's own YAML check (Phase 08) reports them
    /// already, with a better message, and they would show twice.
    static func yamllint(_ data: Data, _ positions: LintPositions, source: String) throws -> [Diagnostic] {
        let output = String(decoding: data, as: UTF8.self)
        // `stdin:3:1: [error] message (rule)`
        let yamllintLine = /^.*?:(\d+):(\d+): \[(error|warning)\] (.*?)(?: \(([\w-]+)\))?$/
        var diagnostics: [Diagnostic] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard let match = String(line).wholeMatch(of: yamllintLine) else {
                throw LintError.failed(tool: "yamllint", detail: String(line.prefix(300)))
            }
            let (_, row, column, level, message, rule) = match.output
            if rule == "syntax" || message.hasPrefix("syntax error") { continue }
            diagnostics.append(positions.diagnostic(
                level == "error" ? .error : .warning, labelled(String(message), rule.map(String.init)),
                source: source, line: Int(row) ?? 1, column: Int(column) ?? 1, unit: .scalars))
        }
        return diagnostics
    }

    // MARK: SwiftLint

    private struct SwiftLintViolation: Decodable {
        let line: Int?
        let character: Int?
        let reason: String
        let rule_id: String
        let severity: String
    }

    /// `swiftlint lint --reporter json`: an array of violations with a
    /// severity of "Warning" or "Error".
    static func swiftlint(_ data: Data, _ positions: LintPositions, source: String) throws -> [Diagnostic] {
        // With nothing to report and `--quiet`, some versions print nothing.
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D }) { return [] }
        return try JSONDecoder().decode([SwiftLintViolation].self, from: data).map { item in
            positions.diagnostic(
                item.severity.lowercased() == "error" ? .error : .warning, labelled(item.reason, item.rule_id),
                source: source, line: item.line ?? 1, column: item.character ?? 1, unit: .utf16)
        }
    }

    // MARK: TFLint

    private struct TFLintReport: Decodable {
        struct Range: Decodable {
            struct Position: Decodable {
                let line: Int
                let column: Int
            }

            let filename: String
            let start: Position
            let end: Position?
        }

        struct Issue: Decodable {
            struct Rule: Decodable {
                let name: String
                let severity: String
            }

            let rule: Rule
            let message: String
            let range: Range
        }

        struct Failure: Decodable {
            /// The headline ("Unclosed configuration block"); `message`
            /// is the paragraph under it.
            let summary: String?
            let message: String
            let severity: String?
            let range: Range?
        }

        let issues: [Issue]
        let errors: [Failure]?
    }

    /// `tflint --format=json`: issues for every file of the module, of
    /// which only `fileName`'s are kept, and errors. An error with a place
    /// in the file (an HCL syntax error) is a problem; one without (a
    /// missing plugin, a bad `.tflint.hcl`) means the run failed.
    static func tflint(_ data: Data, _ positions: LintPositions, source: String, fileName: String) throws -> [Diagnostic] {
        let report = try JSONDecoder().decode(TFLintReport.self, from: data)
        func inFile(_ range: TFLintReport.Range) -> Bool {
            (range.filename as NSString).lastPathComponent == fileName
        }
        var diagnostics = report.issues.filter { inFile($0.range) }.map { issue in
            positions.diagnostic(
                issue.rule.severity.lowercased() == "error" ? .error : .warning,
                labelled(issue.message, issue.rule.name), source: source,
                line: issue.range.start.line, column: issue.range.start.column,
                endLine: issue.range.end?.line, endColumn: issue.range.end?.column, unit: .scalars)
        }
        for failure in report.errors ?? [] {
            guard let range = failure.range else {
                throw LintError.failed(tool: "tflint", detail: String(failure.message.prefix(300)))
            }
            guard inFile(range) else { continue }
            diagnostics.append(positions.diagnostic(
                .error, failure.summary ?? failure.message, source: source, line: range.start.line, column: range.start.column,
                endLine: range.end?.line, endColumn: range.end?.column, unit: .scalars))
        }
        return diagnostics
    }

    // MARK: Swift compiler

    /// `swiftc -parse -diagnostic-style llvm`, on stderr: `<stdin>:2:9:
    /// error: message`, each followed by the source line and a caret, which
    /// are skipped. Output without one such line means it couldn't run.
    static func swiftc(_ stderr: String, _ positions: LintPositions, source: String) throws -> [Diagnostic] {
        let report = /^<stdin>:(\d+):(\d+): (error|warning): (.*)$/
        let diagnostics = stderr.split(whereSeparator: \.isNewline).compactMap { line -> Diagnostic? in
            guard let match = String(line).wholeMatch(of: report) else { return nil }
            let (_, row, column, level, message) = match.output
            return positions.diagnostic(
                level == "error" ? .error : .warning, String(message), source: source,
                line: Int(row) ?? 1, column: Int(column) ?? 1, unit: .utf8)
        }
        if diagnostics.isEmpty { try requireSilence(stderr, tool: "swiftc") }
        return diagnostics
    }

    // MARK: Node.js

    /// `node --check`, on stderr: `[stdin]:2`, the source line, carets
    /// under the mistake (none at the end of the file), then `SyntaxError:
    /// message` and a stack trace. Node stops at the first error.
    ///
    /// `Unexpected token '<'` is dropped: it is how JSX in a `.js` file
    /// looks to Node, and that is a project's choice, not a mistake.
    static func node(_ stderr: String, _ positions: LintPositions, source: String) throws -> [Diagnostic] {
        let lines = stderr.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let prefix = "SyntaxError: "
        guard let place = lines.firstIndex(where: { $0.hasPrefix("[stdin]:") }),
              let row = Int(lines[place].dropFirst("[stdin]:".count)),
              let error = lines[place...].first(where: { $0.hasPrefix(prefix) }) else {
            try requireSilence(stderr, tool: "node")
            return []
        }
        let message = String(error.dropFirst(prefix.count))
        if message == "Unexpected token '<'" { return [] }
        var column = 1
        var length = 0
        if place + 2 < lines.count {
            let carets = lines[place + 2]
            let indent = carets.prefix { $0 == " " || $0 == "\t" }.count
            let width = carets.dropFirst(indent).prefix { $0 == "^" }.count
            if width > 0 { (column, length) = (indent + 1, width) }
        }
        return [positions.diagnostic(.error, message, source: source, line: row, column: column,
                                     endLine: row, endColumn: column + length, unit: .utf16)]
    }

    // MARK: bash

    /// `bash -n`, on stderr: `bash: line 3: message`. Bash stops at the
    /// first error, and the lines after it only repeat it. It gives no
    /// column, so the line's code is underlined.
    ///
    /// macOS ships bash 3.2, which rejects operators bash 4 added; an error
    /// on a line using one is dropped, since a newer bash accepts it.
    static func bash(_ stderr: String, _ positions: LintPositions, source: String, text: String) throws -> [Diagnostic] {
        let report = /^.*?: line (\d+): (.*)$/
        for line in stderr.split(whereSeparator: \.isNewline) {
            guard let match = String(line).wholeMatch(of: report), let row = Int(match.output.1) else { continue }
            let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            let code = row >= 1 && row <= lines.count ? lines[row - 1] : ""
            if ["|&", "&>>", ";&", ";;&"].contains(where: { code.contains($0) }) { return [] }
            let indent = code.prefix(while: \.isWhitespace).utf16.count
            return [positions.diagnostic(.error, String(match.output.2), source: source, line: row, column: indent + 1,
                                         endLine: row, endColumn: code.utf16.count + 1, unit: .utf16)]
        }
        try requireSilence(stderr, tool: "bash")
        return []
    }

    // MARK: Helpers

    /// Tools that print only problems say nothing about a good file, so
    /// other output means the check itself failed.
    private static func requireSilence(_ stderr: String, tool: String) throws {
        guard stderr.allSatisfy(\.isWhitespace) else {
            throw LintError.failed(tool: tool, detail: LintError.summary(stderr: stderr, stdout: Data()))
        }
    }

    /// "message (rule)", or the message alone.
    private static func labelled(_ message: String, _ rule: String?) -> String {
        guard let rule, !rule.isEmpty else { return message }
        return "\(message) (\(rule))"
    }
}
