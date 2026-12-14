import Foundation
import Testing
@testable import MeridianGit

@Suite struct GitLogTests {
    /// One record as `GitLog.arguments`' format writes it: eight fields,
    /// each NUL-terminated, then `tformat`'s newline.
    private func record(_ fields: [String]) -> String {
        fields.map { $0 + "\0" }.joined() + "\n"
    }

    @Test func parsesPagesOfCommits() {
        let output = record(["a1b2c3d4e5", "a1b2c3d", "p1 p2", "Ada Lovelace", "ada@example.com", "1700000000",
                             "HEAD -> main, origin/main, tag: v1.0", "Merge branch 'x'"])
            + record(["p1aaaaaaaa", "p1aaaaa", "", "Bob", "bob@example.com", "1690000000", "",
                      "Subject with: colons, commas\tand tabs"])
        let commits = GitLog.parse(output)
        #expect(commits.count == 2)
        #expect(commits[0].hash == "a1b2c3d4e5")
        #expect(commits[0].shortHash == "a1b2c3d")
        #expect(commits[0].isMerge)
        #expect(commits[0].refs == ["HEAD -> main", "origin/main", "tag: v1.0"])
        #expect(commits[0].date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(commits[1].parents.isEmpty)
        #expect(commits[1].refs.isEmpty)
        #expect(commits[1].subject == "Subject with: colons, commas\tand tabs")
        #expect(commits[1].authorEmail == "bob@example.com")
    }

    @Test func dropsACutOffRecord() {
        let output = record(["aaaa", "aaa", "", "A", "a@x", "1", "", "One"]) + "bbbb\0bbb\0"
        #expect(GitLog.parse(output).map(\.hash) == ["aaaa"])
        #expect(GitLog.parse("").isEmpty)
    }

    @Test func buildsPagedAndFilteredArguments() {
        let first = GitLog.arguments()
        #expect(first.contains("--max-count=200"))
        #expect(!first.contains { $0.hasPrefix("--skip") })
        #expect(first.suffix(2) == ["HEAD", "--"])

        let page = GitLog.arguments(skip: 400, filter: GitLog.Filter(.message, " fix [vpc] "))
        #expect(page.contains("--skip=400"))
        #expect(page.contains("--grep=fix [vpc]"))
        #expect(page.contains("--fixed-strings"))

        #expect(GitLog.arguments(filter: GitLog.Filter(.author, "ada")).contains("--author=ada"))
        #expect(GitLog.arguments(filter: GitLog.Filter(.path, "modules/vpc")).suffix(3) == ["HEAD", "--", "modules/vpc"])
        // An empty filter is no filter.
        #expect(GitLog.arguments(filter: GitLog.Filter(.message, "  ")) == GitLog.arguments())
        #expect(GitLog.arguments(revision: "@{upstream}..HEAD", limit: 50).suffix(2) == ["@{upstream}..HEAD", "--"])
    }

    @Test func parsesACommitHeader() throws {
        let output = ["abcdef123456", "abcdef1", "1111111 2222222", "Ada", "ada@example.com", "1700000000",
                      "HEAD -> main", "Bob", "bob@example.com", "1700000100",
                      "Add the VPC module\n\nWith a body\n\u{1F}and odd bytes.\n\n"].joined(separator: "\0")
        let detail = try #require(GitCommitDetail.parseHeader(output))
        #expect(detail.commit.subject == "Add the VPC module")
        #expect(detail.commit.parents == ["1111111", "2222222"])
        #expect(detail.committerName == "Bob")
        #expect(detail.committerDate == Date(timeIntervalSince1970: 1_700_000_100))
        #expect(detail.message == "Add the VPC module\n\nWith a body\n\u{1F}and odd bytes.")
        #expect(detail.body == "With a body\n\u{1F}and odd bytes.")
        #expect(GitCommitDetail.parseHeader("only\0three\0fields") == nil)
    }

    @Test func parsesChangedFiles() {
        let output = "M\0main.tf\0R087\0old name.tf\0new name.tf\0A\0modules/vpc/vars.tf\0D\0gone.txt\0"
        let files = GitCommitDetail.parseFiles(output)
        #expect(files == [
            .init(status: .modified, path: "main.tf"),
            .init(status: .renamed, path: "new name.tf", oldPath: "old name.tf", similarity: 87),
            .init(status: .added, path: "modules/vpc/vars.tf"),
            .init(status: .deleted, path: "gone.txt"),
        ])
    }

    @Test func comparesAgainstTheFirstParent() {
        let merge = GitCommit(hash: "m", parents: ["p1", "p2"])
        #expect(GitCommitDetail.filesArguments(commit: merge).suffix(2) == ["p1", "m"])
        let root = GitCommit(hash: "r")
        #expect(GitCommitDetail.filesArguments(commit: root).suffix(2) == ["--root", "r"])
        let renamed = GitCommitDetail.ChangedFile(status: .renamed, path: "b", oldPath: "a")
        #expect(GitCommitDetail.diffArguments(commit: merge, file: renamed).suffix(5) == ["p1", "m", "--", "a", "b"])
    }
}

@Suite struct GitRemoteCommandTests {
    @Test func buildsRemoteArguments() {
        #expect(GitRemoteCommand.fetch.arguments == ["fetch", "--prune", "--progress"])
        #expect(GitRemoteCommand.pull(rebase: false).arguments == ["pull", "--ff-only", "--progress"])
        #expect(GitRemoteCommand.pull(rebase: true).arguments == ["pull", "--rebase", "--progress"])
        #expect(GitRemoteCommand.push(setUpstream: "origin").arguments
                == ["push", "--progress", "--set-upstream", "origin", "HEAD"])
        #expect(GitRemoteCommand.push(setUpstream: nil).interactiveArguments == ["git", "push"])
    }

    @Test func syncPullsAndPushesOnlyWithCommitsToSend() {
        let behind = GitSync.tracking(upstream: "origin/main", ahead: 0, behind: 4)
        #expect(GitRemoteCommand.sync(behind, remote: "origin", rebase: false) == [.pull(rebase: false)])
        let both = GitSync.tracking(upstream: "origin/main", ahead: 1, behind: 1)
        #expect(GitRemoteCommand.sync(both, remote: "origin", rebase: true)
                == [.pull(rebase: true), .push(setUpstream: nil)])
        #expect(GitRemoteCommand.sync(.unpublished, remote: "upstream", rebase: false)
                == [.push(setUpstream: "upstream")])
        #expect(GitRemoteCommand.sync(.gone(upstream: "origin/x"), remote: "origin", rebase: false)
                == [.push(setUpstream: "origin")])
    }

    @Test func recognisesAuthenticationFailures() {
        #expect(GitRemoteCommand.isAuthenticationFailure(
            "fatal: could not read Username for 'https://github.com': terminal prompts disabled"))
        #expect(GitRemoteCommand.isAuthenticationFailure("git@github.com: Permission denied (publickey).\nfatal: …"))
        #expect(GitRemoteCommand.isAuthenticationFailure("remote: HTTP Basic: Access denied"))
        #expect(!GitRemoteCommand.isAuthenticationFailure(
            "! [rejected]        main -> main (non-fast-forward)"))
        #expect(!GitRemoteCommand.isAuthenticationFailure("fatal: Not possible to fast-forward, aborting."))
    }

    @Test func readsProgressLines() {
        #expect(GitProgress.parse("Receiving objects:  45% (450/1000), 1.20 MiB | 2.00 MiB/s")
                == GitProgress(phase: "Receiving objects", fraction: 0.45))
        #expect(GitProgress.parse("remote: Counting objects: 100% (12/12), done.")
                == GitProgress(phase: "Counting objects", fraction: 1))
        #expect(GitProgress.parse("Enumerating objects: 12, done.") == GitProgress(phase: "Enumerating objects"))
        #expect(GitProgress.parse("To /tmp/remote.git") == nil)
        #expect(GitProgress.parse("   abc..def  main -> main") == nil)
        #expect(GitProgress.parse("From https://github.com/x/y") == nil)
    }
}
