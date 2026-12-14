import Foundation
import MeridianCore
import Testing
@testable import MeridianGit

/// Phase 07 against real repositories: a bare repository in a temporary
/// folder stands in for the remote, and two clones of it for two people,
/// so fetch, pull, push, incoming/outgoing, history paging, commit detail
/// and branch deletion run the commands the app runs.
@Suite(.serialized) struct GitRemoteTests {
    let context = ExecutionContext()

    /// A temporary folder removed when the test ends.
    private final class Scratch {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meridian-remote-\(UUID().uuidString)")
        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    /// Runs git in `folder` (for setup that `GitService` doesn't offer).
    @discardableResult
    private func git(_ arguments: [String], in folder: URL) async throws -> String {
        try await Exec.shared.run("git", arguments, in: folder, context: context).output
    }

    /// A bare remote with one commit on `main`, and a clone of it.
    private func makeClone(_ scratch: Scratch, name: String = "clone") async throws -> GitService {
        let remote = scratch.url.appendingPathComponent("remote.git")
        if !FileManager.default.fileExists(atPath: remote.path) {
            try await git(["init", "--bare", "--initial-branch=main", remote.path], in: scratch.url)
            let seed = scratch.url.appendingPathComponent("seed")
            try await git(["clone", "--quiet", remote.path, seed.path], in: scratch.url)
            try await configure(seed)
            try await git(["switch", "--quiet", "-c", "main"], in: seed)
            try "base\n".write(to: seed.appendingPathComponent("main.tf"), atomically: true, encoding: .utf8)
            try await git(["add", "-A"], in: seed)
            try await git(["commit", "--quiet", "-m", "Base"], in: seed)
            try await git(["push", "--quiet", "-u", "origin", "main"], in: seed)
        }
        let clone = scratch.url.appendingPathComponent(name)
        try await git(["clone", "--quiet", remote.path, clone.path], in: scratch.url)
        try await configure(clone)
        let repository = try #require(await GitService.detect(in: clone, context: context))
        return GitService(repository: repository)
    }

    private func configure(_ folder: URL) async throws {
        try await git(["config", "user.name", "Test"], in: folder)
        try await git(["config", "user.email", "test@example.com"], in: folder)
        try await git(["config", "commit.gpgsign", "false"], in: folder)
    }

    private func commit(_ text: String, file: String, message: String, in service: GitService) async throws {
        try text.write(to: service.repository.topLevel.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try await service.stageAll(context: context)
        try await service.commit(message: message, amend: false, context: context)
    }

    /// Runs a remote command to the end, returning its output lines.
    @discardableResult
    private func run(_ command: GitRemoteCommand, on service: GitService) async throws -> [OutputLine] {
        var lines: [OutputLine] = []
        for try await line in service.remote(command, context: context) { lines.append(line) }
        return lines
    }

    @Test func pushesFetchesAndPullsWithProgress() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch, name: "alice")
        let bob = try await makeClone(scratch, name: "bob")

        try await commit("alice\n", file: "alice.tf", message: "Alice's change", in: alice)
        var status = try await alice.status(context: context)
        #expect(status.branch.ahead == 1)
        let (outgoing, none) = try await alice.outgoingAndIncoming(context: context)
        #expect(outgoing.map(\.subject) == ["Alice's change"])
        #expect(none.isEmpty)

        let pushed = try await run(.push(setUpstream: nil), on: alice)
        // git writes progress and the ref update to stderr.
        #expect(pushed.contains { $0.text.contains("main -> main") })
        status = try await alice.status(context: context)
        #expect(status.branch.ahead == 0)

        let fetched = try await run(.fetch, on: bob)
        #expect(fetched.contains { $0.text.contains("main") })
        status = try await bob.status(context: context)
        #expect(status.branch.behind == 1)
        let (_, incoming) = try await bob.outgoingAndIncoming(context: context)
        #expect(incoming.map(\.subject) == ["Alice's change"])

        try await run(.pull(rebase: false), on: bob)
        status = try await bob.status(context: context)
        #expect(status.branch.behind == 0)
        #expect(FileManager.default.fileExists(atPath: bob.repository.topLevel.appendingPathComponent("alice.tf").path))
    }

    @Test func fastForwardOnlyPullRefusesDivergedHistoryReadably() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch, name: "alice")
        let bob = try await makeClone(scratch, name: "bob")
        try await commit("a\n", file: "a.tf", message: "A", in: alice)
        try await run(.push(setUpstream: nil), on: alice)
        try await commit("b\n", file: "b.tf", message: "B", in: bob)

        do {
            try await run(.pull(rebase: false), on: bob)
            Issue.record("a fast-forward-only pull of diverged history should fail")
        } catch let error as ExecError {
            #expect(error.details.lowercased().contains("fast-forward"))
            #expect(!GitRemoteCommand.isAuthenticationFailure(error.details))
        }

        // With rebase the same pull succeeds, putting B on top of A.
        try await run(.pull(rebase: true), on: bob)
        let log = try await bob.log(context: context)
        #expect(log.prefix(2).map(\.subject) == ["B", "A"])
    }

    @Test func publishesANewBranchAndSetsItsUpstream() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch)
        try await alice.createBranch("feature/vpc", context: context)
        #expect(try await alice.status(context: context).branch.sync == .unpublished)

        try await run(.push(setUpstream: "origin"), on: alice)
        let status = try await alice.status(context: context)
        #expect(status.branch.upstream == "origin/feature/vpc")

        try await alice.setUpstream(of: "feature/vpc", to: nil, context: context)
        #expect(try await alice.status(context: context).branch.upstream == nil)
        try await alice.setUpstream(of: "feature/vpc", to: "origin/feature/vpc", context: context)
        #expect(try await alice.status(context: context).branch.upstream == "origin/feature/vpc")
    }

    @Test func cancellingAStreamStopsGit() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch)
        let task = Task {
            for try await _ in alice.remote(.fetch, context: context) {}
        }
        task.cancel()
        // Either it was stopped, or it finished before the cancel landed.
        do { try await task.value } catch let error as ExecError {
            guard case .cancelled = error else { Issue.record("unexpected \(error.summary)"); return }
        }
    }

    @Test func pagesHistoryAndReadsCommitDetail() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch)
        for index in 1...5 {
            try await commit("\(index)\n", file: "n.tf", message: "Change \(index)", in: alice)
        }
        try FileManager.default.moveItem(at: alice.repository.topLevel.appendingPathComponent("n.tf"),
                                         to: alice.repository.topLevel.appendingPathComponent("renamed.tf"))
        try await alice.stageAll(context: context)
        try await alice.commit(message: "Rename\n\nBecause.", amend: false, context: context)

        let first = try await alice.log(limit: 3, context: context)
        let second = try await alice.log(skip: 3, limit: 3, context: context)
        #expect(first.map(\.subject) == ["Rename", "Change 5", "Change 4"])
        #expect(second.map(\.subject) == ["Change 3", "Change 2", "Change 1"])
        #expect(first[0].refs.contains("HEAD -> main"))

        let byMessage = try await alice.log(filter: GitLog.Filter(.message, "change 2"), context: context)
        #expect(byMessage.map(\.subject) == ["Change 2"])
        let byPath = try await alice.log(filter: GitLog.Filter(.path, "main.tf"), context: context)
        #expect(byPath.map(\.subject) == ["Base"])
        let byAuthor = try await alice.log(filter: GitLog.Filter(.author, "nobody"), context: context)
        #expect(byAuthor.isEmpty)

        let detail = try await alice.commitDetail(first[0].hash, context: context)
        #expect(detail.body == "Because.")
        #expect(detail.files == [.init(status: .renamed, path: "renamed.tf", oldPath: "n.tf", similarity: 100)])

        let change = try await alice.commitDetail(first[1].hash, context: context)
        let diff = try await alice.diff(of: try #require(change.files.first), in: change.commit, context: context)
        #expect(diff.files.first?.hunks.first?.lines.map(\.kind) == [.removed, .added])

        // The first commit compares against nothing.
        let root = try await alice.commitDetail(try #require(byPath.first).hash, context: context)
        #expect(root.files == [.init(status: .added, path: "main.tf")])
    }

    @Test func deletesBranchesWithTheRightGuard() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch)
        try await alice.createBranch("merged", context: context)
        try await alice.createBranch("unmerged", context: context)
        try await commit("x\n", file: "x.tf", message: "Only here", in: alice)
        let main = try #require(try await alice.branches(context: context).first { $0.name == "main" })
        try await alice.switchTo(main, context: context)

        let branches = try await alice.branches(context: context)
        let merged = try #require(branches.first { $0.name == "merged" })
        let unmerged = try #require(branches.first { $0.name == "unmerged" })
        #expect(await alice.isMerged(merged, context: context))
        #expect(!(await alice.isMerged(unmerged, context: context)))

        try await alice.deleteBranch("merged", force: false, context: context)
        await #expect(throws: ExecError.self) {
            try await alice.deleteBranch("unmerged", force: false, context: context)
        }
        try await alice.deleteBranch("unmerged", force: true, context: context)
        #expect(Set(try await alice.branches(context: context).filter { !$0.isRemote }.map(\.name)) == ["main"])
    }

    @Test func createsABranchFromAnOlderCommitAndStashes() async throws {
        let scratch = try Scratch()
        let alice = try await makeClone(scratch)
        let base = try #require(try await alice.log(context: context).first)
        try await commit("later\n", file: "main.tf", message: "Later", in: alice)

        try "dirty\n".write(to: alice.repository.topLevel.appendingPathComponent("main.tf"),
                            atomically: true, encoding: .utf8)
        try await alice.stash(message: "Meridian: before switching", context: context)
        #expect(try await alice.status(context: context).isClean)
        #expect(try await git(["stash", "list"], in: alice.repository.topLevel).contains("Meridian: before switching"))

        try await alice.createBranch("hotfix", at: base.hash, context: context)
        let head = try await alice.log(limit: 1, context: context)
        #expect(head.first?.hash == base.hash)
        #expect(try await alice.status(context: context).branch.head == "hotfix")
    }
}
