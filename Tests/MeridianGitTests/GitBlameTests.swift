import Foundation
import Testing
@testable import MeridianGit

@Suite struct GitBlameTests {
    /// Porcelain output for three lines: two from one commit (its fields
    /// given once), one not committed yet.
    static let sample = """
        4234bff0123456789abcdef0123456789abcdef0 1 1 2
        author Ada Lovelace
        author-mail <ada@example.com>
        author-time 1700000000
        author-tz +0000
        committer Ada Lovelace
        committer-mail <ada@example.com>
        committer-time 1700000000
        committer-tz +0000
        summary Add the editor
        filename main.tf
        \tresource "a" "b" {
        4234bff0123456789abcdef0123456789abcdef0 2 2
        \t  name = "x"
        0000000000000000000000000000000000000000 3 3 1
        author External file (--contents)
        author-mail <external.file>
        author-time 1700000100
        author-tz +0000
        committer External file (--contents)
        committer-mail <external.file>
        committer-time 1700000100
        committer-tz +0000
        summary Version of main.tf from main.tf
        previous 4234bff0123456789abcdef0123456789abcdef0 main.tf
        filename main.tf
        \t}

        """

    @Test func parsesCommitsPerLine() throws {
        let blame = try #require(GitBlame.parse(Self.sample))
        #expect(blame.lines.count == 3)
        let first = try #require(blame.commit(atLine: 1))
        #expect(first.author == "Ada Lovelace")
        #expect(first.authorMail == "ada@example.com")
        #expect(first.authorTime == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(first.summary == "Add the editor")
        #expect(first.shortHash == "4234bff")
        #expect(!first.isUncommitted)
        #expect(blame.commit(atLine: 2) == first)
        #expect(blame.commit(atLine: 3)?.isUncommitted == true)
        #expect(blame.commit(atLine: 4) == nil)
        #expect(blame.commit(atLine: 0) == nil)
    }

    @Test func rejectsOtherOutput() {
        #expect(GitBlame.parse("fatal: no such path 'x' in HEAD\n") == nil)
        #expect(GitBlame.parse("")?.lines.isEmpty == true)
    }

    @Test func blamesStandardInputOnlyWhenAsked() {
        #expect(GitBlame.arguments(fileName: "main.tf", fromStandardInput: false)
                == ["blame", "--porcelain", "--", "main.tf"])
        #expect(GitBlame.arguments(fileName: "main.tf", fromStandardInput: true)
                == ["blame", "--porcelain", "--contents", "-", "--", "main.tf"])
    }

    /// Runs the real `git` on a scratch repository, so a change in its
    /// porcelain format shows up here.
    @Test func parsesRealGitOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "one\ntwo\n".write(to: root.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
        func git(_ args: [String], input: String? = nil) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "user.name=Test", "-c", "user.email=t@example.com"] + args
            process.currentDirectoryURL = root
            let out = Pipe(), inPipe = Pipe()
            process.standardOutput = out
            process.standardError = Pipe()
            process.standardInput = inPipe
            try process.run()
            if let input { inPipe.fileHandleForWriting.write(Data(input.utf8)) }
            try inPipe.fileHandleForWriting.close()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        _ = try git(["init", "-q"])
        _ = try git(["add", "f.txt"])
        _ = try git(["commit", "-q", "-m", "First"])
        let output = try git(GitBlame.arguments(fileName: "f.txt", fromStandardInput: true), input: "one\nnew\ntwo\n")
        let blame = try #require(GitBlame.parse(output))
        #expect(blame.lines.count == 3)
        #expect(blame.commit(atLine: 1)?.author == "Test")
        #expect(blame.commit(atLine: 1)?.summary == "First")
        #expect(blame.commit(atLine: 2)?.isUncommitted == true)
        #expect(blame.commit(atLine: 3)?.isUncommitted == false)
    }
}
