import Foundation
import Testing
@testable import MeridianCore

@Suite struct StickyFoldersTests {
    /// Rows from an indented outline: two spaces per level, a trailing "/"
    /// marks a folder (expanded when the next line is deeper).
    private func rows(_ outline: String) -> [FileRow] {
        let lines = outline.split(separator: "\n").map(String.init)
        return lines.enumerated().map { index, line in
            let depth = (line.count - line.drop { $0 == " " }.count) / 2
            let name = line.trimmingCharacters(in: .whitespaces)
            let isDirectory = name.hasSuffix("/")
            let next = index + 1 < lines.count ? lines[index + 1] : ""
            let nextDepth = (next.count - next.drop { $0 == " " }.count) / 2
            return FileRow(path: "\(index)", name: name, depth: depth, isDirectory: isDirectory,
                           isExpanded: isDirectory && nextDepth > depth)
        }
    }

    private let tree = """
        modules/
          vpc/
            main.tf
            outputs.tf
            variables.tf
          rds/
            main.tf
        README.md
        """

    private func layout(_ top: Double, max: Int = 7) -> StickyFolders.Layout {
        StickyFolders.layout(rows: rows(tree), top: top, rowHeight: 10, maxCount: max)
    }

    @Test func nothingSticksAtTheTop() {
        #expect(layout(0) == .none)
    }

    @Test func scrolledFoldersStackOutermostFirst() {
        // Half a row down, vpc/ has already slid under the second slot.
        #expect(layout(5) == .init(rows: [0, 1], offset: 0))
        // Two rows down: modules/ and vpc/ both stick.
        #expect(layout(20) == .init(rows: [0, 1], offset: 0))
    }

    @Test func theDeepestHeaderIsPushedUpWhenItsFolderEnds() {
        // vpc's contents end at 50; with two headers the slot bottom is 35 + 20 = 55.
        #expect(layout(35) == .init(rows: [0, 1], offset: -5))
        // Past vpc, rds takes the second slot.
        #expect(layout(50) == .init(rows: [0, 5], offset: 0))
        // modules ends at 70 (README.md): pushed up by the root file.
        #expect(layout(65) == .init(rows: [0], offset: -5))
        #expect(layout(70) == .none)
    }

    @Test func theCountIsCapped() {
        #expect(layout(20, max: 1) == .init(rows: [0], offset: 0))
    }

    @Test func ancestorsSkipMissingLevels() {
        // Filtered rows can jump two levels.
        let filtered = rows("a/\n    deep.tf\n  b/\n    c.tf")
        #expect(StickyFolders.ancestors(of: 1, in: filtered) == [0])
        #expect(StickyFolders.ancestors(of: 3, in: filtered) == [0, 2])
    }
}
