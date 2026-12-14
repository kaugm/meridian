import Foundation
import Testing
@testable import MeridianCore

@Suite struct TextSearchTests {
    private func matches(_ text: String, _ query: TextSearch.Query) throws -> [TextSearch.Match] {
        TextSearch.matches(in: text, expression: try query.expression())
    }

    @Test func plainTextIgnoresCaseAndEscapes() throws {
        let found = try matches("a = 1\n  CIDR_block = var.cidr\nb.c = 2\n", .init(text: "cidr_block"))
        #expect(found.count == 1)
        #expect(found[0].line == 2)
        #expect(found[0].column == 3)
        // Leading whitespace is dropped from the preview, and the range follows.
        #expect(found[0].preview == "CIDR_block = var.cidr")
        #expect(found[0].ranges == [0..<10])
        // "." is literal in plain text.
        #expect(try matches("abc\nb.c\n", .init(text: "b.c")).map(\.line) == [2])
    }

    @Test func caseSensitiveAndRegex() throws {
        #expect(try matches("Name\nname\n", .init(text: "name", caseSensitive: true)).map(\.line) == [2])
        let found = try matches("count = 3\nfor_each = x\n", .init(text: "^(count|for_each)\\b", isRegex: true))
        #expect(found.map(\.line) == [1, 2])
        #expect(throws: (any Error).self) { try TextSearch.Query(text: "(", isRegex: true).expression() }
    }

    @Test func everyMatchOnALineIsHighlighted() throws {
        let found = try matches("tag tag", .init(text: "tag"))
        #expect(found.count == 1)
        #expect(found[0].ranges == [0..<3, 4..<7])
    }

    @Test func runSkipsBinaryFilesAndStopsAtTheLimit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("hit\nmiss\nhit\n".utf8).write(to: root.appendingPathComponent("a.tf"))
        try Data([0x68, 0x69, 0x74, 0x00]).write(to: root.appendingPathComponent("b.bin"))
        let many = String(repeating: "hit\n", count: TextSearch.matchLimit + 5)
        try Data(many.utf8).write(to: root.appendingPathComponent("c.txt"))

        let result = try TextSearch.run(root: root, paths: ["a.tf", "b.bin", "missing.tf", "c.txt"],
                                        query: .init(text: "hit"))
        #expect(result.files.map(\.path) == ["a.tf", "c.txt"])
        #expect(result.files[0].matches.map(\.line) == [1, 3])
        #expect(result.matchCount == TextSearch.matchLimit)
        #expect(result.isTruncated)
    }

    // MARK: Replacing

    private func replace(_ text: String, _ query: TextSearch.Query, with replacement: String,
                         line: Int? = nil) throws -> (text: String, count: Int) {
        TextSearch.replace(in: text, expression: try query.expression(),
                           template: query.template(for: replacement), line: line)
    }

    @Test func plainReplacementIsLiteral() throws {
        let result = try replace("a.b = 1\nA.B = 2\naxb\n", .init(text: "a.b"), with: "$1\\x")
        #expect(result.text == "$1\\x = 1\n$1\\x = 2\naxb\n")
        #expect(result.count == 2)
    }

    @Test func regexReplacementUsesCaptureGroups() throws {
        let result = try replace("region = \"eu-west-1\"\nregion = \"us-east-1\"",
                                 .init(text: "\"(\\w+)-(\\w+)-1\"", isRegex: true), with: "\"$2-$1-2\"")
        #expect(result.text == "region = \"west-eu-2\"\nregion = \"east-us-2\"")
        #expect(result.count == 2)
    }

    @Test func replaceWorksLineByLineAsTheSearchDoes() throws {
        // "^" matches at each line's start, and empty matches are skipped,
        // as in the search.
        let anchored = try replace("x\ny\n", .init(text: "^", isRegex: true), with: "#")
        #expect(anchored.count == 0)
        #expect(try replace("x\ny\n", .init(text: "^(.)", isRegex: true), with: "#$1").text == "#x\n#y\n")
        // A pattern can't reach across a line break.
        #expect(try replace("a\nb", .init(text: "a\\nb", isRegex: true), with: "c").count == 0)
    }

    @Test func replaceOnOneLineOnly() throws {
        let result = try replace("tag\ntag tag\ntag", .init(text: "tag"), with: "x", line: 2)
        #expect(result.text == "tag\nx x\ntag")
        #expect(result.count == 2)
        #expect(try replace("tag", .init(text: "tag"), with: "x", line: 5).count == 0)
    }

    @Test func replacementPreviewSplitsMatches() throws {
        let query = TextSearch.Query(text: "(v)(\\d)", isRegex: true)
        let segments = TextSearch.replacementPreview(of: "a v1 b v2", expression: try query.expression(),
                                                     template: query.template(for: "$2$1"))
        #expect(segments == [
            .init(text: "a ", replacement: nil),
            .init(text: "v1", replacement: "1v"),
            .init(text: " b ", replacement: nil),
            .init(text: "v2", replacement: "2v"),
        ])
    }

    @Test func runSearchesUnsavedTextInPlaceOfTheFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("old\n".utf8).write(to: root.appendingPathComponent("a.tf"))
        let result = try TextSearch.run(root: root, paths: ["a.tf", "b.tf"], query: .init(text: "new"),
                                        overrides: ["a.tf": "new\nnew\n", "b.tf": "x\nnew"])
        #expect(result.files.map(\.path) == ["a.tf", "b.tf"])
        #expect(result.files[1].matches.map(\.line) == [2])
    }
}
