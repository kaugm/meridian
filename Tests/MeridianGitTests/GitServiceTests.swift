import Foundation
import MeridianCore
import Testing
@testable import MeridianGit

/// Integration tests against real repositories in a temporary folder:
/// the arguments `GitService` builds must do what the Git pane promises.
@Suite(.serialized) struct GitServiceTests {
    let context = ExecutionContext()

    /// A fresh repository with an author set, so commits work on any machine.
    private func makeRepository() async throws -> (URL, GitService) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("meridian-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await GitService.initialize(folder, context: context)
        let repository = try #require(await GitService.detect(in: folder, context: context))
        let service = GitService(repository: repository)
        try await service.run(["config", "user.name", "Test"], context: context)
        try await service.run(["config", "user.email", "test@example.com"], context: context)
        try await service.run(["config", "commit.gpgsign", "false"], context: context)
        return (repository.topLevel, service)
    }

    private func write(_ text: String, to name: String, in folder: URL) throws {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    @Test func stagesCommitsAndAmends() async throws {
        let (folder, git) = try await makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("one\n", to: "a.txt", in: folder)

        var status = try await git.status(context: context)
        #expect(status.branch.isUnborn)
        #expect(status.untracked.map(\.path) == ["a.txt"])

        try await git.stage(["a.txt"], context: context)
        status = try await git.status(context: context)
        #expect(status.staged.first?.staged == .added)

        // Unstaging before the first commit leaves the file untracked.
        try await git.unstage(["a.txt"], unborn: true, context: context)
        status = try await git.status(context: context)
        #expect(status.untracked.map(\.path) == ["a.txt"])

        try await git.stageAll(context: context)
        try await git.commit(message: "First commit\n\nWith a body.", amend: false, context: context)
        status = try await git.status(context: context)
        #expect(status.isClean)
        #expect(!status.branch.isUnborn)
        #expect(try await git.lastCommitMessage(context: context) == "First commit\n\nWith a body.")

        try await git.commit(message: "Reworded", amend: true, context: context)
        #expect(try await git.lastCommitMessage(context: context) == "Reworded")
        let last = await git.lastCommit(context: context)
        #expect(last?.subject == "Reworded")
    }

    @Test func unstagesDiscardsAndDiffs() async throws {
        let (folder, git) = try await makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("one\ntwo\n", to: "a.txt", in: folder)
        try await git.stageAll(context: context)
        try await git.commit(message: "Base", amend: false, context: context)

        try write("one\nTWO\n", to: "a.txt", in: folder)
        var diff = try await git.diff("a.txt", mode: .unstaged, untracked: false, unborn: false, context: context)
        #expect(diff.files.first?.hunks.first?.lines.map(\.kind) == [.context, .removed, .added])
        let markers = await git.lineChanges("a.txt", context: context)
        #expect(markers.map(\.line) == [1])
        #expect(markers.map(\.kind) == [.modified])

        try await git.stage(["a.txt"], context: context)
        diff = try await git.diff("a.txt", mode: .staged, untracked: false, unborn: false, context: context)
        #expect(diff.files.count == 1)
        try await git.unstage(["a.txt"], unborn: false, context: context)
        var status = try await git.status(context: context)
        #expect(status.staged.isEmpty)
        #expect(status.unstaged.first?.unstaged == .modified)

        try await git.discard(["a.txt"], context: context)
        status = try await git.status(context: context)
        #expect(status.isClean)
        #expect(try String(contentsOf: folder.appendingPathComponent("a.txt"), encoding: .utf8) == "one\ntwo\n")

        try write("new\n", to: "b.txt", in: folder)
        diff = try await git.diff("b.txt", mode: .unstaged, untracked: true, unborn: false, context: context)
        #expect(diff.files.first?.hunks.first?.lines == [GitDiff.Line(kind: .added, text: "new", newNumber: 1)])
    }

    @Test func createsAndSwitchesBranches() async throws {
        let (folder, git) = try await makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("x\n", to: "x.txt", in: folder)
        try await git.stageAll(context: context)
        try await git.commit(message: "Base", amend: false, context: context)
        let original = try await git.status(context: context).branch.head

        try await git.createBranch("feature/test", context: context)
        #expect(try await git.status(context: context).branch.head == "feature/test")

        let branches = try await git.branches(context: context)
        #expect(Set(branches.map(\.name)) == Set([original, "feature/test"].compactMap { $0 }))
        #expect(branches.first { $0.isCurrent }?.name == "feature/test")

        let back = try #require(branches.first { $0.name == original })
        try await git.switchTo(back, context: context)
        #expect(try await git.status(context: context).branch.head == original)
    }

    @Test func failedCommitReportsGitsOutput() async throws {
        let (folder, git) = try await makeRepository()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Nothing staged: git refuses and explains on its output.
        do {
            try await git.commit(message: "Empty", amend: false, context: context)
            Issue.record("commit should have failed")
        } catch {
            #expect(!error.details.isEmpty)
        }
    }
}
