import Foundation
import MeridianCore
import Testing
@testable import MeridianLint

@Test func moduleLinks() {
    #expect(MeridianLint.moduleName == "MeridianLint")
}

private let file = URL(filePath: "/project/src/app.py")

private func parse(_ linter: Linter, _ output: String, text: String, file: URL = file) throws -> [Diagnostic] {
    try linter.diagnostics(stdout: Data(output.utf8), stderr: "", text: text, file: file)
}

// MARK: Positions

@Suite struct LintPositionsTests {
    @Test func scalarColumnsBecomeUTF16() {
        // "é" is one scalar and one UTF-16 unit; "😀" is one scalar and two units.
        let positions = LintPositions("a😀b = 1\nx")
        #expect(positions.utf16Column(line: 1, column: 3, unit: .scalars) == 4)
        #expect(positions.utf16Column(line: 1, column: 3, unit: .utf16) == 3)
        #expect(positions.utf16Column(line: 2, column: 1, unit: .scalars) == 1)
    }

    @Test func clampsToTheText() {
        let positions = LintPositions("abc\r\nde")
        #expect(positions.utf16Column(line: 1, column: 40, unit: .scalars) == 4)
        #expect(positions.utf16Column(line: 2, column: 2, unit: .utf16) == 2)
        #expect(positions.utf16Column(line: 9, column: 2, unit: .utf16) == 2)
        let diagnostic = positions.diagnostic(.warning, "m", source: "t", line: 0, column: 0, unit: .utf16)
        #expect(diagnostic.line == 1 && diagnostic.column == 1 && diagnostic.length == 0)
    }

    @Test func lengthStopsAtTheEndOfTheFirstLine() {
        let positions = LintPositions("hello world\nnext")
        let same = positions.diagnostic(.error, "m", source: "t", line: 1, column: 7, endLine: 1, endColumn: 12, unit: .utf16)
        #expect(same.column == 7 && same.length == 5)
        let spanning = positions.diagnostic(.error, "m", source: "t", line: 1, column: 7, endLine: 2, endColumn: 3, unit: .utf16)
        #expect(spanning.length == 5)
    }
}

// MARK: Reports

@Suite struct LintReportTests {
    @Test func ruff() throws {
        let text = "import os\nx = (\n"
        let output = """
            [
              {"cell": null, "code": "F401", "end_location": {"column": 10, "row": 1},
               "filename": "/project/src/app.py", "fix": null, "location": {"column": 8, "row": 1},
               "message": "`os` imported but unused", "noqa_row": 1, "url": "https://docs.astral.sh/ruff/rules/unused-import"},
              {"cell": null, "code": null, "end_location": {"column": 1, "row": 3},
               "filename": "/project/src/app.py", "fix": null, "location": {"column": 1, "row": 3},
               "message": "SyntaxError: Expected ')', found newline", "noqa_row": null, "url": null}
            ]
            """
        let diagnostics = try parse(.ruff, output, text: text)
        #expect(diagnostics.count == 2)
        #expect(diagnostics[0] == Diagnostic(severity: .warning, message: "`os` imported but unused (F401)",
                                             line: 1, column: 8, length: 2, source: "ruff"))
        #expect(diagnostics[1].severity == .error)
        #expect(diagnostics[1].message == "SyntaxError: Expected ')', found newline")
        #expect(try parse(.ruff, "[]", text: text).isEmpty)
    }

    @Test func eslint() throws {
        let text = "const x = 1;\nfoo(\n"
        let output = """
            [{"filePath": "/project/src/app.js", "messages": [
              {"ruleId": "no-unused-vars", "severity": 2, "message": "'x' is assigned a value but never used.",
               "line": 1, "column": 7, "nodeType": "Identifier", "endLine": 1, "endColumn": 8},
              {"ruleId": "semi", "severity": 1, "message": "Missing semicolon.", "line": 2, "column": 5},
              {"ruleId": null, "fatal": true, "severity": 2, "message": "Parsing error: Unexpected token", "line": 3, "column": 1}
            ], "errorCount": 2, "warningCount": 1}]
            """
        let diagnostics = try parse(.eslint, output, text: text)
        #expect(diagnostics.map(\.severity) == [.error, .warning, .error])
        #expect(diagnostics[0].message == "'x' is assigned a value but never used. (no-unused-vars)")
        #expect(diagnostics[0].column == 7 && diagnostics[0].length == 1)
        #expect(diagnostics[2].message == "Parsing error: Unexpected token")
        #expect(diagnostics.allSatisfy { $0.source == "ESLint" })
    }

    @Test func eslintDropsIgnoredFiles() throws {
        let output = """
            [{"filePath": "/project/dist/app.js", "messages": [
              {"ruleId": null, "severity": 1, "message": "File ignored because of a matching ignore pattern."}
            ]}]
            """
        #expect(try parse(.eslint, output, text: "x").isEmpty)
    }

    @Test func yamllint() throws {
        let text = "key: value   \nlist:\n- é: 1\n"
        let output = """
            stdin:1:11: [error] trailing spaces (trailing-spaces)
            stdin:1:1: [warning] missing document start "---" (document-start)
            stdin:4:1: [error] syntax error: expected <block end>, but found '-' (syntax)
            stdin:3:4: [warning] too few spaces after colon (colons)
            """
        let diagnostics = try parse(.yamllint, output, text: text)
        #expect(diagnostics.count == 3)
        #expect(diagnostics[0] == Diagnostic(severity: .error, message: "trailing spaces (trailing-spaces)",
                                             line: 1, column: 11, source: "yamllint"))
        #expect(diagnostics[1].message == "missing document start \"---\" (document-start)")
        #expect(diagnostics[2].line == 3 && diagnostics[2].column == 4)
        #expect(try parse(.yamllint, "", text: text).isEmpty)
    }

    @Test func yamllintFailure() {
        #expect(throws: LintError.self) {
            try parse(.yamllint, "Traceback (most recent call last):", text: "")
        }
    }

    @Test func swiftlint() throws {
        let output = """
            [{"character": 5, "file": null, "line": 2, "reason": "Variable name 'x' should be between 3 and 40 characters long",
              "rule_id": "identifier_name", "severity": "Error", "type": "Identifier Name"},
             {"character": null, "file": null, "line": 1, "reason": "Lines should not have trailing whitespace",
              "rule_id": "trailing_whitespace", "severity": "Warning", "type": "Trailing Whitespace"}]
            """
        let diagnostics = try parse(.swiftlint, output, text: "import Foundation \nlet x = 1\n")
        #expect(diagnostics.map(\.severity) == [.error, .warning])
        #expect(diagnostics[0].line == 2 && diagnostics[0].column == 5)
        #expect(diagnostics[1].column == 1)
        #expect(diagnostics[0].message.hasSuffix("(identifier_name)"))
        #expect(try parse(.swiftlint, "\n", text: "").isEmpty)
    }

    @Test func tflintKeepsTheLintedFile() throws {
        let tf = URL(filePath: "/project/infra/main.tf")
        let output = """
            {"issues": [
              {"rule": {"name": "terraform_unused_declarations", "severity": "warning", "link": "https://x"},
               "message": "variable \\"region\\" is declared but not used",
               "range": {"filename": "main.tf", "start": {"line": 1, "column": 1}, "end": {"line": 1, "column": 18}},
               "callers": []},
              {"rule": {"name": "terraform_typed_variables", "severity": "warning", "link": "https://x"},
               "message": "other file", "range": {"filename": "variables.tf", "start": {"line": 1, "column": 1}}, "callers": []}
             ],
             "errors": [
              {"message": "Argument or block definition required", "severity": "error",
               "range": {"filename": "main.tf", "start": {"line": 3, "column": 2}, "end": {"line": 3, "column": 3}}}
             ]}
            """
        let diagnostics = try parse(.tflint, output, text: "variable \"region\" {}\n\n x\n", file: tf)
        #expect(diagnostics.count == 2)
        #expect(diagnostics[0].message == "variable \"region\" is declared but not used (terraform_unused_declarations)")
        #expect(diagnostics[0].length == 17)
        #expect(diagnostics[1] == Diagnostic(severity: .error, message: "Argument or block definition required",
                                             line: 3, column: 2, length: 1, source: "TFLint"))
    }

    @Test func tflintErrorWithoutAPlaceFails() {
        let output = #"{"issues": [], "errors": [{"message": "Failed to initialize plugins", "severity": "error"}]}"#
        #expect(throws: LintError.failed(tool: "tflint", detail: "Failed to initialize plugins")) {
            try parse(.tflint, output, text: "", file: URL(filePath: "/p/main.tf"))
        }
    }

    @Test func unreadableOutputFails() {
        #expect(throws: LintError.failed(tool: "eslint", detail: "Oops! Something went wrong!")) {
            try Linter.eslint.diagnostics(stdout: Data(), stderr: "\nOops! Something went wrong!\nmore", text: "", file: file)
        }
    }
}

// MARK: Real output

/// Reports captured from the tools themselves (ruff 0.17.7, ESLint 10.17.0,
/// SwiftLint 0.65.1, TFLint 0.66.0), in the exact form each prints.
@Suite struct RealReportTests {
    @Test func ruffWithSeverityAndName() throws {
        let output = #"""
            [{"cell": null, "code": "F821", "end_location": {"column": 21, "row": 2},
              "filename": "/p/t.py", "fix": null, "location": {"column": 18, "row": 2},
              "message": "Undefined name `os2`", "name": "undefined-name", "noqa_row": 2,
              "severity": "error", "url": "https://docs.astral.sh/ruff/rules/undefined-name"},
             {"cell": null, "code": "invalid-syntax", "end_location": {"column": 1, "row": 4},
              "filename": "/p/t.py", "fix": null, "location": {"column": 1, "row": 4},
              "message": "unexpected EOF while parsing", "name": "invalid-syntax", "noqa_row": null,
              "severity": "error", "url": null}]
            """#
        let text = "import os\nname = \"é😀\"; x = os2\ny = (\n"
        let diagnostics = try parse(.ruff, output, text: text)
        // Ruff counts characters: column 18 is UTF-16 column 19 after the emoji.
        #expect(diagnostics[0] == Diagnostic(severity: .warning, message: "Undefined name `os2` (F821)",
                                             line: 2, column: 19, length: 3, source: "ruff"))
        #expect(diagnostics[1].severity == .error)
        #expect(diagnostics[1].message == "unexpected EOF while parsing (invalid-syntax)")
    }

    @Test func eslintWithSuggestions() throws {
        let output = #"""
            [{"filePath":"/p/index.js","messages":[{"ruleId":"no-unused-vars","severity":2,
              "message":"'url' is assigned a value but never used.","line":4,"column":9,"messageId":"unusedVar",
              "endLine":4,"endColumn":12,"suggestions":[{"messageId":"removeVar","data":{"varName":"url"},
              "fix":{"range":[97,131],"text":""},"desc":"Remove unused variable 'url'."}]}],
              "suppressedMessages":[],"errorCount":1,"fatalErrorCount":0,"warningCount":0,"fixableErrorCount":0,
              "fixableWarningCount":0,"source":"x","usedDeprecatedRules":[]}]
            """#
        let diagnostics = try parse(.eslint, output, text: "\n\n\n  const url = 1;\n")
        #expect(diagnostics == [Diagnostic(severity: .error, message: "'url' is assigned a value but never used. (no-unused-vars)",
                                           line: 4, column: 9, length: 3, source: "ESLint")])
    }

    @Test func eslintWithoutAConfigFails() {
        let stderr = "\nOops! Something went wrong! :(\n\nESLint: 10.17.0\n\nESLint couldn't find an eslint.config.* file.\n"
        #expect(throws: LintError.failed(tool: "eslint", detail: "Oops! Something went wrong! :(")) {
            try Linter.eslint.diagnostics(stdout: Data(), stderr: stderr, text: "", file: file)
        }
    }

    @Test func swiftlintPrettyPrinted() throws {
        let output = """
            [
              {
                "character" : 20,
                "file" : null,
                "line" : 3,
                "reason" : "Sendable conformance is redundant on an actor-isolated type",
                "rule_id" : "redundant_sendable",
                "severity" : "Warning",
                "type" : "Redundant Sendable"
              }
            ]
            """
        let diagnostics = try parse(.swiftlint, output, text: "\n\npublic final class Store: Sendable {}\n")
        #expect(diagnostics == [Diagnostic(severity: .warning,
                                           message: "Sendable conformance is redundant on an actor-isolated type (redundant_sendable)",
                                           line: 3, column: 20, source: "SwiftLint")])
    }

    @Test func tflintSyntaxErrorUsesItsSummary() throws {
        let output = #"""
            {"issues":[],"errors":[{"summary":"Unclosed configuration block","message":"There is no closing brace for this block before the end of the file.","severity":"error","range":{"filename":"broken.tf","start":{"line":1,"column":14},"end":{"line":1,"column":15}}}]}
            """#
        let diagnostics = try parse(.tflint, output, text: "variable \"x\" {\n", file: URL(filePath: "/p/broken.tf"))
        #expect(diagnostics == [Diagnostic(severity: .error, message: "Unclosed configuration block",
                                           line: 1, column: 14, length: 1, source: "TFLint")])
    }

    @Test func swiftlintGetsTheCommandLineToolsToolchain() {
        let clt = "/Library/Developer/CommandLineTools"
        #expect(Linter.swiftlint.environment(developerDirectory: clt, inherited: [:]) == ["TOOLCHAIN_DIR": clt])
        #expect(Linter.swiftlint.environment(developerDirectory: "/Applications/Xcode.app/Contents/Developer",
                                             inherited: [:]).isEmpty)
        #expect(Linter.swiftlint.environment(developerDirectory: clt, inherited: ["TOOLCHAIN_DIR": "/mine"]).isEmpty)
        #expect(Linter.ruff.environment(developerDirectory: clt, inherited: [:]).isEmpty)
    }
}

// MARK: Syntax checks

/// The languages' own tools report on stderr (ADR 0038).
@Suite struct SyntaxCheckTests {
    private func check(_ linter: Linter, _ stderr: String, text: String) throws -> [Diagnostic] {
        try linter.diagnostics(stdout: Data(), stderr: stderr, text: text, file: file)
    }

    @Test func swiftCountsBytes() throws {
        let stderr = """
            <stdin>:1:28: error: expected initial value after '='
            let s = "éé😀"; let x =
                                   ^

            """
        let diagnostics = try check(.swiftc, stderr, text: "let s = \"éé😀\"; let x = \n")
        // 27 bytes before it, of which the accents and the emoji take 8
        // and only 4 UTF-16 units.
        #expect(diagnostics == [Diagnostic(severity: .error, message: "expected initial value after '='",
                                           line: 1, column: 24, length: 0, source: "Swift")])
    }

    @Test func nodeSyntaxError() throws {
        let stderr = """
            [stdin]:1
            const a = ;
                      ^

            SyntaxError: Unexpected token ';'
                at wrapSafe (node:internal/modules/cjs/loader:1713:18)
            """
        #expect(try check(.node, stderr, text: "const a = ;\n")
            == [Diagnostic(severity: .error, message: "Unexpected token ';'", line: 1, column: 11, length: 1, source: "Node.js")])
    }

    @Test func nodeIgnoresJSX() throws {
        let stderr = "[stdin]:1\nconst a = <div/>;\n          ^\n\nSyntaxError: Unexpected token '<'\n"
        #expect(try check(.node, stderr, text: "const a = <div/>;\n").isEmpty)
    }

    @Test func bashReportsItsFirstError() throws {
        let stderr = "/bin/bash: line 2: syntax error near unexpected token `fi'\n/bin/bash: line 2: `fi'\n"
        #expect(try check(.bash, stderr, text: "echo hi\n  fi\n")
            == [Diagnostic(severity: .error, message: "syntax error near unexpected token `fi'",
                           line: 2, column: 3, length: 2, source: "bash")])
    }

    @Test func bash4OperatorsAreNotErrors() throws {
        let stderr = "/bin/bash: line 1: syntax error near unexpected token `&'\n/bin/bash: line 1: `a |& b'\n"
        #expect(try check(.bash, stderr, text: "a |& b\n").isEmpty)
    }

    @Test(arguments: [Linter.swiftc, .node, .bash]) func silenceIsClean(linter: Linter) throws {
        #expect(try check(linter, "", text: "x").isEmpty)
        #expect(throws: LintError.self) { try check(linter, "could not start\n", text: "x") }
    }
}

// MARK: Choosing linters

@Suite struct LinterTests {
    @Test func lintersForALanguage() {
        #expect(Linter.linters(for: .python, fileName: "app.py") == [.ruff])
        #expect(Linter.linters(for: .hcl, fileName: "main.tf") == [.tflint])
        #expect(Linter.linters(for: .hcl, fileName: "prod.tfvars").isEmpty)
        #expect(Linter.linters(for: .hcl, fileName: ".terraform.lock.hcl").isEmpty)
        #expect(Linter.linters(for: .swift, fileName: "App.swift") == [.swiftlint, .swiftc])
        #expect(Linter.linters(for: .javascript, fileName: "index.js") == [.eslint, .node])
        #expect(Linter.linters(for: .javascript, fileName: "App.jsx") == [.eslint])
        #expect(Linter.linters(for: .javascript, fileName: "app.ts") == [.eslint])
        #expect(Linter.linters(for: .shell, fileName: "build.sh") == [.bash])
        #expect(Linter.linters(for: .shell, fileName: ".zshrc").isEmpty)
        #expect(Linter.linters(for: .shell, fileName: ".env.local").isEmpty)
    }

    @Test func shebangsRuleLintersOut() {
        #expect(Linter.bash.accepts("#!/bin/bash\necho zsh\n"))
        #expect(!Linter.bash.accepts("#!/usr/bin/env zsh\n"))
        #expect(!Linter.node.accepts("#!/usr/bin/env bun\n"))
        #expect(Linter.node.accepts("const bun = 1\n"))
    }

    @Test func nodeIsToldAboutModules() {
        let module = "--input-type=module"
        let js = URL(filePath: "/p/a.js")
        #expect(Linter.node.arguments(for: js, text: "import x from 'y'\n").contains(module))
        #expect(!Linter.node.arguments(for: js, text: "const x = require('y')\n").contains(module))
        #expect(!Linter.node.arguments(for: js, text: "import('y')\n").contains(module))
        #expect(Linter.node.arguments(for: URL(filePath: "/p/a.mjs"), text: "").contains(module))
    }

    @Test func stdinLintersNameTheFile() {
        let arguments = Linter.ruff.arguments(for: file)
        #expect(arguments.suffix(3) == ["--stdin-filename", file.path, "-"])
        #expect(Linter.eslint.arguments(for: file).contains("--stdin"))
        #expect(Linter.tflint.workingDirectory(for: URL(filePath: "/p/infra/main.tf"), root: URL(filePath: "/p"))
            == URL(filePath: "/p/infra/"))
    }

    @Test func everyLinterIsATool() {
        #expect(Set(Linter.all.map(\.tool)) == Set(Tool.linters))
    }
}

// MARK: Running

@Suite struct LintServiceTests {
    /// A folder with an executable script standing in for a linter.
    private func project(script: String, at relative: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let tool = root.appending(path: relative)
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + script).write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return root
    }

    @Test func runsAProjectLocalLinterOnTheText() async throws {
        // Echoes back the first line of stdin as a ruff message, which
        // proves the live text reached it.
        let root = try project(script: """
            read -r line
            printf '[{"code":"X1","message":"%s","location":{"row":1,"column":1},"end_location":{"row":1,"column":3}}]' "$line"
            """, at: ".venv/bin/ruff")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = LintService(exec: Exec(baseEnvironment: [:], loginShellPATH: { "/usr/bin:/bin" }))
        let executable = try #require(await service.executable(for: .ruff, root: root))
        #expect(executable.hasSuffix("/.venv/bin/ruff"))
        let diagnostics = try await service.lint(.ruff, executable: executable, text: "hello\n",
                                                 file: root.appending(path: "a.py"), root: root,
                                                 context: ExecutionContext())
        #expect(diagnostics == [Diagnostic(severity: .warning, message: "hello (X1)", line: 1, column: 1, length: 2, source: "ruff")])
    }

    @Test func missingLinterIsNil() async {
        let service = LintService(exec: Exec(baseEnvironment: [:], loginShellPATH: { "/nonexistent" }))
        #expect(await service.executable(for: .swiftlint, root: URL(filePath: "/nonexistent")) == nil)
    }

    @Test func aCrashIsAFailure() async throws {
        let root = try project(script: "echo 'config not found' >&2\nexit 2\n", at: "node_modules/.bin/eslint")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = LintService(exec: Exec(baseEnvironment: [:], loginShellPATH: { "/usr/bin:/bin" }))
        let executable = try #require(await service.executable(for: .eslint, root: root))
        await #expect(throws: LintError.failed(tool: "eslint", detail: "config not found")) {
            try await service.lint(.eslint, executable: executable, text: "x", file: root.appending(path: "a.js"),
                                   root: root, context: ExecutionContext())
        }
    }
}
