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
}
