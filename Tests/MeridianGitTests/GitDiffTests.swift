import Foundation
import Testing
@testable import MeridianGit

@Suite struct GitDiffTests {
    @Test func parsesHunksWithLineNumbers() {
        let diff = GitDiff.parse("""
        diff --git a/main.tf b/main.tf
        index 1111111..2222222 100644
        --- a/main.tf
        +++ b/main.tf
        @@ -1,4 +1,4 @@ resource "x" "y" {
         a
        -b
        +B
         c
         d
        @@ -10 +10,2 @@
         j
        +k

        """)
        #expect(diff.files.count == 1)
        let file = diff.files[0]
        #expect(file.path == "main.tf")
        #expect(file.change == .modified)
        #expect(file.hunks.count == 2)
        let first = file.hunks[0]
        #expect(first.section == "resource \"x\" \"y\" {")
        #expect(first.lines.map(\.kind) == [.context, .removed, .added, .context, .context])
        #expect(first.lines[1].oldNumber == 2 && first.lines[1].newNumber == nil)
        #expect(first.lines[2].newNumber == 2 && first.lines[2].oldNumber == nil)
        #expect(first.lines[4].oldNumber == 4 && first.lines[4].newNumber == 4)
        #expect(file.hunks[1].oldCount == 1 && file.hunks[1].newCount == 2)
    }

    @Test func parsesRenamesWithSpaces() {
        let diff = GitDiff.parse("""
        diff --git a/docs/old name.md b/docs/new name.md
        similarity index 90%
        rename from docs/old name.md
        rename to docs/new name.md
        index 1..2 100644
        --- a/docs/old name.md
        +++ b/docs/new name.md
        @@ -1 +1 @@
        -x
        +y

        """)
        let file = diff.files[0]
        #expect(file.change == .renamed)
        #expect(file.similarity == 90)
        #expect(file.oldPath == "docs/old name.md")
        #expect(file.newPath == "docs/new name.md")
    }

    @Test func parsesPureRenameWithoutHunks() {
        let diff = GitDiff.parse("""
        diff --git a/a b c b/a b c
        similarity index 100%
        rename from a b c
        rename to d e f

        """)
        #expect(diff.files[0].oldPath == "a b c")
        #expect(diff.files[0].newPath == "d e f")
        #expect(diff.files[0].hunks.isEmpty)
    }

    @Test func parsesBinaryAddedDeletedAndModeChanges() {
        let diff = GitDiff.parse("""
        diff --git a/logo.png b/logo.png
        new file mode 100644
        index 0000000..1234567
        Binary files /dev/null and b/logo.png differ
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        index 1234567..0000000
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -bye
        diff --git a/run.sh b/run.sh
        old mode 100644
        new mode 100755

        """)
        #expect(diff.files.count == 3)
        #expect(diff.files[0].isBinary && diff.files[0].change == .added && diff.files[0].path == "logo.png")
        #expect(diff.files[1].change == .deleted && diff.files[1].oldPath == "gone.txt" && diff.files[1].newPath == nil)
        #expect(diff.files[1].hunks[0].lines == [GitDiff.Line(kind: .removed, text: "bye", oldNumber: 1)])
        #expect(diff.files[2].isModeChangeOnly)
        #expect(diff.files[2].newMode == "100755")
    }

    @Test func marksMissingNewlines() {
        let diff = GitDiff.parse("""
        diff --git a/x b/x
        --- a/x
        +++ b/x
        @@ -1 +1 @@
        -old
        \\ No newline at end of file
        +new
        \\ No newline at end of file

        """)
        let lines = diff.files[0].hunks[0].lines
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.missingNewline })
    }

    @Test func unquotesPaths() {
        #expect(GitDiff.unquote("\"tab\\there\"") == "tab\there")
        #expect(GitDiff.unquote("\"caf\\303\\251.md\"") == "café.md")
        #expect(GitDiff.unquote("plain") == "plain")
        let split = GitDiff.splitGitHeader("\"a/caf\\303\\251.md\" \"b/caf\\303\\251.md\"")
        #expect(split?.0 == "café.md" && split?.1 == "café.md")
    }

    @Test func buildsArguments() {
        #expect(GitDiff.arguments(mode: .staged, paths: ["a"]).suffix(3) == ["--cached", "--", "a"])
        #expect(GitDiff.arguments(mode: .head, paths: ["a"], contextLines: 0).suffix(4) == ["-U0", "HEAD", "--", "a"])
    }

    @Test func gutterMarkersFromZeroContextHunks() {
        let file = GitDiff.parse("""
        diff --git a/x b/x
        --- a/x
        +++ b/x
        @@ -2,0 +3,2 @@
        +a
        +b
        @@ -5 +7 @@
        -c
        +C
        @@ -9,2 +10,0 @@
        -d
        -e

        """).files[0]
        let markers = GitLineChanges.markers(for: file)
        #expect(markers.map(\.line) == [2, 3, 6, 10])
        #expect(markers.map(\.kind) == [.added, .added, .modified, .deleted])
    }
}

@Suite struct WordDiffTests {
    @Test func highlightsChangedWords() {
        let result = WordDiff.compare("instance_type = \"t3.micro\"", "instance_type = \"t3.large\"")
        let new = "instance_type = \"t3.large\"" as NSString
        #expect(result.added.map { new.substring(with: $0) } == ["large"])
        let old = "instance_type = \"t3.micro\"" as NSString
        #expect(result.removed.map { old.substring(with: $0) } == ["micro"])
    }

    @Test func mergesAdjacentChanges() {
        let result = WordDiff.compare("a b c", "a x y c")
        let new = "a x y c" as NSString
        #expect(result.added.map { new.substring(with: $0) } == ["x y"])
    }

    @Test func pairsReplacementRuns() {
        let lines: [GitDiff.Line] = [
            .init(kind: .context, text: ""), .init(kind: .removed, text: "a"), .init(kind: .removed, text: "b"),
            .init(kind: .added, text: "A"), .init(kind: .context, text: ""), .init(kind: .added, text: "z"),
        ]
        let pairs = WordDiff.pairs(in: lines)
        #expect(pairs.count == 1)
        #expect(pairs[0].removed == 1 && pairs[0].added == 3)
    }

    @Test func comparesHugeLinesWhole() {
        let long = String(repeating: "a ", count: 500)
        let result = WordDiff.compare(long, long + "b")
        #expect(result.added.count == 1 && result.added[0].location == 0)
    }
}
