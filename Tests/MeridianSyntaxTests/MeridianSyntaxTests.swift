import Foundation
import Testing
@testable import MeridianSyntax

@Test func moduleLinks() {
    #expect(MeridianSyntax.moduleName == "MeridianSyntax")
}

// MARK: Helpers

/// The role that wins at the start of `needle` (its `occurrence`th match)
/// once all highlights are applied in order, as the editor does.
@MainActor
private func role(of needle: String, in text: String, _ language: SyntaxLanguage, occurrence: Int = 1) -> SyntaxRole? {
    let highlighter = SyntaxHighlighter(language: language)
    let string = text as NSString
    highlighter.setText(string)
    return role(of: needle, in: string, highlighter: highlighter, occurrence: occurrence)
}

@MainActor
private func role(of needle: String, in text: NSString, highlighter: SyntaxHighlighter, occurrence: Int = 1) -> SyntaxRole? {
    var search = NSRange(location: 0, length: text.length)
    var found = NSRange(location: NSNotFound, length: 0)
    for _ in 0..<occurrence {
        found = text.range(of: needle, options: [], range: search)
        guard found.location != NSNotFound else { return nil }
        search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
    }
    var winner: SyntaxRole?
    for highlight in highlighter.highlights(in: NSRange(location: 0, length: text.length))
    where NSLocationInRange(found.location, highlight.range) {
        winner = highlight.role
    }
    return winner
}

// MARK: Languages

@Suite struct SyntaxLanguageTests {
    @Test(arguments: SyntaxLanguage.allCases)
    func queryCompiles(_ language: SyntaxLanguage) throws {
        let query = try SyntaxLanguage.compileQuery(language)
        // Every capture names a role, or it would never be coloured.
        for index in 0..<query.captureCount {
            let name = try #require(query.captureName(for: index))
            #expect(SyntaxRole(captureName: name) != nil, "\(language): @\(name)")
        }
    }

    @Test func detectsByName() {
        #expect(SyntaxLanguage.detect(fileName: "values.yaml") == .yaml)
        #expect(SyntaxLanguage.detect(fileName: "main.tf") == .hcl)
        #expect(SyntaxLanguage.detect(fileName: ".terraform.lock.hcl") == .hcl)
        #expect(SyntaxLanguage.detect(fileName: "terraform.tfstate") == .json)
        #expect(SyntaxLanguage.detect(fileName: "Dockerfile.prod") == .dockerfile)
        #expect(SyntaxLanguage.detect(fileName: "deploy.sh") == .bash)
        #expect(SyntaxLanguage.detect(fileName: ".env.local") == .bash)
        #expect(SyntaxLanguage.detect(fileName: "README.md") == .markdown)
        #expect(SyntaxLanguage.detect(fileName: ".meridian.toml") == .toml)
        #expect(SyntaxLanguage.detect(fileName: "handler.py") == .python)
        #expect(SyntaxLanguage.detect(fileName: "index.mjs") == .javascript)
        #expect(SyntaxLanguage.detect(fileName: "Package.swift") == .swift)
        #expect(SyntaxLanguage.detect(fileName: "notes.txt") == nil)
    }

    @Test func detectsByShebang() {
        #expect(SyntaxLanguage.detect(fileName: "deploy", firstLine: "#!/usr/bin/env bash") == .bash)
        #expect(SyntaxLanguage.detect(fileName: "run", firstLine: "#!/bin/zsh") == .bash)
        #expect(SyntaxLanguage.detect(fileName: "tool", firstLine: "#!/usr/bin/env python3") == .python)
        #expect(SyntaxLanguage.detect(fileName: "cli", firstLine: "#!/usr/bin/env node") == .javascript)
        #expect(SyntaxLanguage.detect(fileName: "script", firstLine: "#!/usr/bin/swift") == .swift)
        #expect(SyntaxLanguage.detect(fileName: "data", firstLine: "#!/usr/bin/env ruby") == nil)
    }

    @Test func rolesFromCaptureNames() {
        #expect(SyntaxRole(captureName: "string.special") == .string)
        #expect(SyntaxRole(captureName: "keyword") == .keyword)
        #expect(SyntaxRole(captureName: "none") == nil)
    }
}

// MARK: Highlighting

@MainActor
@Suite struct SyntaxHighlighterTests {
    @Test func yaml() {
        let text = """
            # comment
            name: web
            replicas: 3
            enabled: true
            "quoted": &anchor value
            list:
              - item
            """
        #expect(role(of: "# comment", in: text, .yaml) == .comment)
        #expect(role(of: "name", in: text, .yaml) == .property)
        #expect(role(of: "web", in: text, .yaml) == .string)
        #expect(role(of: "3", in: text, .yaml) == .number)
        #expect(role(of: "true", in: text, .yaml) == .constant)
        #expect(role(of: "\"quoted\"", in: text, .yaml) == .property)
        #expect(role(of: "anchor", in: text, .yaml) == .label)
        #expect(role(of: "item", in: text, .yaml) == .string)
    }

    @Test func json() {
        let text = #"{"key": "value\n", "n": 1.5, "ok": null}"#
        #expect(role(of: "\"key\"", in: text, .json) == .property)
        #expect(role(of: "\"value", in: text, .json) == .string)
        #expect(role(of: "\\n", in: text, .json) == .escape)
        #expect(role(of: "1.5", in: text, .json) == .number)
        #expect(role(of: "null", in: text, .json) == .constant)
    }

    @Test func hcl() {
        let text = """
            resource "aws_instance" "web" {
              ami   = var.ami
              count = 2
              tags  = { Name = "web-${var.env}" }
              name  = lower("X") # comment
            }
            """
        #expect(role(of: "resource", in: text, .hcl) == .keyword)
        #expect(role(of: "\"aws_instance\"", in: text, .hcl) == .type)
        #expect(role(of: "ami", in: text, .hcl) == .property)
        #expect(role(of: "var", in: text, .hcl) == .keyword)
        #expect(role(of: "2", in: text, .hcl) == .number)
        #expect(role(of: "\"web-", in: text, .hcl) == .string)
        #expect(role(of: "${", in: text, .hcl) == .escape)
        #expect(role(of: "lower", in: text, .hcl) == .function)
        #expect(role(of: "# comment", in: text, .hcl) == .comment)
    }

    @Test func bash() {
        let text = """
            #!/bin/sh
            if [ -n "$HOME" ]; then
              echo "hi $USER" --flag
            fi
            """
        #expect(role(of: "#!/bin/sh", in: text, .bash) == .comment)
        #expect(role(of: "if", in: text, .bash) == .keyword)
        #expect(role(of: "echo", in: text, .bash) == .function)
        #expect(role(of: "\"hi", in: text, .bash) == .string)
        #expect(role(of: "$USER", in: text, .bash) == .variable)
        #expect(role(of: "--flag", in: text, .bash) == .constant)
    }

    @Test func toml() {
        let text = """
            [files]
            exclude = ["dist"] # why
            depth = 2
            """
        #expect(role(of: "files", in: text, .toml) == .type)
        #expect(role(of: "exclude", in: text, .toml) == .property)
        #expect(role(of: "\"dist\"", in: text, .toml) == .string)
        #expect(role(of: "2", in: text, .toml) == .number)
        #expect(role(of: "# why", in: text, .toml) == .comment)
    }

    @Test func dockerfileAndMarkdown() {
        let docker = "FROM alpine:3.20 AS build\nRUN echo \"hi\"\n"
        #expect(role(of: "FROM", in: docker, .dockerfile) == .keyword)
        #expect(role(of: "alpine", in: docker, .dockerfile) == .type)
        let markdown = "# Title\n\nSome text.\n\n```sh\nls\n```\n"
        #expect(role(of: "Title", in: markdown, .markdown) == .heading)
        #expect(role(of: "ls", in: markdown, .markdown) == .literal)
        #expect(role(of: "Some", in: markdown, .markdown) == nil)
    }

    @Test func python() {
        let text = """
            @cache
            def handler(event, context=None):  # entry
                name = f"hi {event['name']}\\n"
                return Client(region="eu").get(MAX_SIZE, 42)
            """
        #expect(role(of: "@cache", in: text, .python) == .label)
        #expect(role(of: "def", in: text, .python) == .keyword)
        #expect(role(of: "handler", in: text, .python) == .function)
        #expect(role(of: "None", in: text, .python) == .constant)
        #expect(role(of: "# entry", in: text, .python) == .comment)
        #expect(role(of: "f\"hi", in: text, .python) == .string)
        #expect(role(of: "{event", in: text, .python) == .escape)
        #expect(role(of: "event[", in: text, .python) == .variable)
        #expect(role(of: "\\n", in: text, .python) == .escape)
        #expect(role(of: "Client", in: text, .python) == .function)
        #expect(role(of: "region", in: text, .python) == .property)
        #expect(role(of: "get", in: text, .python) == .function)
        #expect(role(of: "MAX_SIZE", in: text, .python) == .constant)
        #expect(role(of: "42", in: text, .python) == .number)
    }

    @Test func javascript() {
        let text = """
            // entry
            export async function handler(event) {
              const client = new Client({ region: "eu" });
              const url = `${BASE_URL}/items\\n`;
              return client.send(event.body, 42, null);
            }
            """
        #expect(role(of: "// entry", in: text, .javascript) == .comment)
        #expect(role(of: "export", in: text, .javascript) == .keyword)
        #expect(role(of: "handler", in: text, .javascript) == .function)
        #expect(role(of: "Client", in: text, .javascript) == .type)
        #expect(role(of: "region", in: text, .javascript) == .property)
        #expect(role(of: "\"eu\"", in: text, .javascript) == .string)
        #expect(role(of: "${", in: text, .javascript) == .escape)
        #expect(role(of: "BASE_URL", in: text, .javascript) == .constant)
        #expect(role(of: "\\n", in: text, .javascript) == .escape)
        #expect(role(of: "send", in: text, .javascript) == .function)
        #expect(role(of: "body", in: text, .javascript) == .property)
        #expect(role(of: "42", in: text, .javascript) == .number)
        #expect(role(of: "null", in: text, .javascript) == .constant)
    }

    @Test func swift() {
        let text = """
            /// Docs.
            @MainActor
            public final class Store: Sendable {
                func load(path: String) async throws -> Int {
                    let name = "file \\(path)\\n"
                    return try await reader.read(at: name, limit: 42) ?? nil
                }
            }
            """
        #expect(role(of: "/// Docs.", in: text, .swift) == .comment)
        #expect(role(of: "@MainActor", in: text, .swift) == .label)
        #expect(role(of: "public", in: text, .swift) == .keyword)
        #expect(role(of: "class", in: text, .swift) == .keyword)
        #expect(role(of: "Store", in: text, .swift) == .type)
        #expect(role(of: "func", in: text, .swift) == .keyword)
        #expect(role(of: "load", in: text, .swift) == .function)
        #expect(role(of: "String", in: text, .swift) == .type)
        #expect(role(of: "throws", in: text, .swift) == .keyword)
        #expect(role(of: "\"file", in: text, .swift) == .string)
        #expect(role(of: "\\(", in: text, .swift) == .escape)
        #expect(role(of: "path)", in: text, .swift) == .variable)
        #expect(role(of: "\\n", in: text, .swift) == .escape)
        #expect(role(of: "read(", in: text, .swift) == .function)
        #expect(role(of: "reader", in: text, .swift) == nil)
        #expect(role(of: "limit", in: text, .swift) == .property)
        #expect(role(of: "42", in: text, .swift) == .number)
        #expect(role(of: "nil", in: text, .swift) == .constant)
    }

    /// Incremental reparsing must end where a fresh parse of the same text does.
    @Test func editsMatchAFreshParse() {
        let storage = NSMutableString(string: "name: web\nport: 80\n")
        let highlighter = SyntaxHighlighter(language: .yaml)
        highlighter.setText(storage)
        var changes: [NSRange?] = []
        highlighter.onChange = { changes.append($0) }

        // Turn `port: 80` into `port: "80"` and add a comment line.
        storage.replaceCharacters(in: NSRange(location: 16, length: 2), with: "\"80\"")
        highlighter.apply(SyntaxEdit(location: 16, oldLength: 2, newLength: 4,
                                     start: .init(line: 1, column: 6), oldEnd: .init(line: 1, column: 8),
                                     newEnd: .init(line: 1, column: 10)), to: storage)
        storage.insert("# end\n", at: 0)
        highlighter.apply(SyntaxEdit(location: 0, oldLength: 0, newLength: 6,
                                     start: .init(line: 0, column: 0), oldEnd: .init(line: 0, column: 0),
                                     newEnd: .init(line: 1, column: 0)), to: storage)

        let fresh = SyntaxHighlighter(language: .yaml)
        fresh.setText(storage.copy() as! NSString)
        let all = NSRange(location: 0, length: storage.length)
        #expect(highlighter.highlights(in: all) == fresh.highlights(in: all))
        #expect(role(of: "\"80\"", in: storage, highlighter: highlighter) == .string)
        #expect(role(of: "# end", in: storage, highlighter: highlighter) == .comment)
        #expect(changes.count == 2)
    }

    @Test func largeTextParsesInBackground() async {
        let line = "key: value # note\n"
        let text = String(repeating: line, count: SyntaxHighlighter.synchronousLimit / line.utf16.count + 10) as NSString
        let highlighter = SyntaxHighlighter(language: .yaml)
        await withCheckedContinuation { continuation in
            highlighter.onChange = { range in
                if range == nil { continuation.resume() }
            }
            highlighter.setText(text)
            #expect(highlighter.highlights(in: NSRange(location: 0, length: 10)).isEmpty)
        }
        #expect(role(of: "# note", in: text, highlighter: highlighter) == .comment)
    }
}
