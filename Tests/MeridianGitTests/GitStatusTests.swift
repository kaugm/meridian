import Foundation
import Testing
@testable import MeridianGit

@Suite struct GitStatusTests {
    /// Porcelain v2 with every record kind, NUL-separated as `-z` writes it.
    static let fixture = [
        "# branch.oid 1234567890abcdef1234567890abcdef12345678",
        "# branch.head main",
        "# branch.upstream origin/main",
        "# branch.ab +2 -1",
        "1 .M N... 100644 100644 100644 aaaa bbbb README.md",
        "1 A. N... 000000 100644 100644 0000 cccc src/new file.tf",
        "1 MD N... 100644 100644 000000 dddd eeee modules/vpc/main.tf",
        "2 R. N... 100644 100644 100644 ffff ffff R100 docs/after.md",
        "docs/before.md",
        "u UU N... 100644 100644 100644 100644 1111 2222 3333 conflict.yaml",
        "? notes/todo.txt",
        "? scratch/",
        "! build/out.bin",
    ].joined(separator: "\0") + "\0"

    @Test func parsesBranchHeaders() {
        let status = GitStatus.parse(Self.fixture)
        #expect(status.branch.head == "main")
        #expect(status.branch.upstream == "origin/main")
        #expect(status.branch.ahead == 2)
        #expect(status.branch.behind == 1)
        #expect(status.branch.sync == .tracking(upstream: "origin/main", ahead: 2, behind: 1))
    }

    @Test func parsesEveryEntryKind() {
        let status = GitStatus.parse(Self.fixture)
        #expect(status.entries.count == 8)
        #expect(status.unstaged.map(\.path) == ["README.md", "modules/vpc/main.tf"])
        #expect(status.staged.map(\.path) == ["src/new file.tf", "modules/vpc/main.tf", "docs/after.md"])
        let renamed = status.staged.last
        #expect(renamed?.staged == .renamed)
        #expect(renamed?.originalPath == "docs/before.md")
        #expect(status.conflicts.first?.conflictCode == "UU")
        #expect(status.untracked.map(\.path) == ["notes/todo.txt", "scratch/"])
        #expect(status.entries.last?.kind == .ignored)
        let both = status.entries.first { $0.path == "modules/vpc/main.tf" }
        #expect(both?.staged == .modified)
        #expect(both?.unstaged == .deleted)
    }

    @Test func readsUnbornDetachedAndGoneBranches() {
        let unborn = GitStatus.parse("# branch.oid (initial)\0# branch.head main\0")
        #expect(unborn.branch.isUnborn)
        #expect(unborn.branch.sync == nil)

        let detached = GitStatus.parse("# branch.oid abc\0# branch.head (detached)\0")
        #expect(detached.branch.head == nil)
        #expect(detached.branch.sync == nil)

        let gone = GitStatus.parse("# branch.oid abc\0# branch.head x\0# branch.upstream origin/x\0")
        #expect(gone.branch.sync == .gone(upstream: "origin/x"))

        let local = GitStatus.parse("# branch.oid abc\0# branch.head x\0")
        #expect(local.branch.sync == .unpublished)
        #expect(local.isClean)
    }

    @Test func badgesRollUpToFolders() {
        let badges = GitBadges(status: GitStatus.parse(Self.fixture), prefix: "")
        #expect(badges.files["README.md"] == .modified)
        #expect(badges.files["scratch"] == .untracked)
        #expect(badges.files["conflict.yaml"] == .conflicted)
        #expect(badges.folders["modules"] == .deleted)
        #expect(badges.folders["modules/vpc"] == .deleted)
        #expect(badges.status(for: "src") == .added)
        // Ignored files get no badge.
        #expect(badges.status(for: "build") == nil)
    }

    @Test func badgesFollowTheProjectFolderBelowTheTopLevel() {
        let badges = GitBadges(status: GitStatus.parse(Self.fixture), prefix: "modules/")
        #expect(badges.files == ["vpc/main.tf": .deleted])
        #expect(badges.folders == ["vpc": .deleted])
    }

    @Test func readsRevParse() {
        let folder = URL(fileURLWithPath: "/repo/infra")
        let repo = GitRepository.parse("/repo\n/repo/.git\ninfra/\n", folder: folder)
        #expect(repo?.topLevel.path == "/repo")
        #expect(repo?.prefix == "infra/")
        let relative = GitRepository.parse("/repo\n.git\n\n", folder: URL(fileURLWithPath: "/repo"))
        #expect(relative?.gitDirectory.path == "/repo/.git")
        #expect(relative?.prefix == "")
    }
}

@Suite struct GitBranchTests {
    @Test func parsesForEachRef() {
        let line = { (fields: [String]) in fields.joined(separator: "\u{1F}") }
        let output = [
            line(["*", "refs/heads/main", "main", "origin/main", "[ahead 1, behind 2]", "abc1234", "1700000000", "Fix: a\u{1F}b"]),
            line([" ", "refs/heads/old", "old", "origin/old", "[gone]", "def5678", "1600000000", "Old"]),
            line([" ", "refs/remotes/origin/HEAD", "origin", "", "", "abc1234", "1700000000", "x"]),
            line([" ", "refs/remotes/origin/feature/x", "origin/feature/x", "", "", "9999999", "1650000000", "Feature"]),
        ].joined(separator: "\n") + "\n"
        let branches = GitBranch.parseList(output)
        #expect(branches.count == 3)
        #expect(branches[0].isCurrent && branches[0].ahead == 1 && branches[0].behind == 2)
        #expect(branches[0].subject == "Fix: a\u{1F}b")
        #expect(branches[1].isGone)
        #expect(branches[2].isRemote && branches[2].localName == "feature/x")
    }

    @Test func checksNewBranchNames() {
        #expect(GitBranch.problem(withName: "feature/vpc-peering") == nil)
        #expect(GitBranch.problem(withName: "") != nil)
        #expect(GitBranch.problem(withName: "has space") != nil)
        #expect(GitBranch.problem(withName: "a..b") != nil)
        #expect(GitBranch.problem(withName: "x.lock") != nil)
        #expect(GitBranch.problem(withName: "-x") != nil)
        #expect(GitBranch.problem(withName: "a/.b") != nil)
        #expect(GitBranch.problem(withName: "main", existing: [GitBranch(name: "main")]) != nil)
    }
}
