import Foundation
import Testing
@testable import MeridianGit

@Suite struct GitHeadTests {
    @Test func parsesBranchesAndDetachedHeads() {
        #expect(GitHead.parse("ref: refs/heads/main\n") == .branch("main"))
        #expect(GitHead.parse("ref: refs/heads/feature/x") == .branch("feature/x"))
        #expect(GitHead.parse("ref: refs/remotes/origin/main") == .branch("refs/remotes/origin/main"))
        #expect(GitHead.parse("4579bc1e2f0a9d8c7b6a5f4e3d2c1b0a99887766\n") == .detached("4579bc1"))
        #expect(GitHead.parse("") == nil)
        #expect(GitHead.parse("not a head") == nil)
    }

    @Test func parsesGitDirPointers() {
        #expect(GitHead.parseGitDirPointer("gitdir: ../.git/worktrees/x\n") == "../.git/worktrees/x")
        #expect(GitHead.parseGitDirPointer("something else") == nil)
    }

    @Test func findsTheGitFolderAboveAndThroughPointers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo")
        let nested = repo.appendingPathComponent("a/b")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let gitDir = repo.appendingPathComponent(".git")
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: gitDir.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)

        let found = try #require(GitHead.gitDirectory(containing: nested))
        #expect(found.standardizedFileURL.path == gitDir.standardizedFileURL.path)
        #expect(GitHead.read(gitDirectory: found) == .branch("main"))

        // A worktree's `.git` is a file pointing at its own git folder.
        let worktree = root.appendingPathComponent("wt")
        let worktreeGit = gitDir.appendingPathComponent("worktrees/wt")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktreeGit, withIntermediateDirectories: true)
        try "gitdir: ../repo/.git/worktrees/wt\n".write(to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/topic\n".write(to: worktreeGit.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        let pointed = try #require(GitHead.gitDirectory(containing: worktree))
        #expect(pointed.path == worktreeGit.standardizedFileURL.path)
        #expect(GitHead.read(gitDirectory: pointed) == .branch("topic"))
    }
}
