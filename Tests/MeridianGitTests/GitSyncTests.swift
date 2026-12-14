import Foundation
import Testing
@testable import MeridianGit

@Suite struct GitSyncTests {
    @Test func parsesAheadAndBehind() {
        #expect(GitSync.parse("origin/main\t[ahead 2, behind 1]\n") == .tracking(upstream: "origin/main", ahead: 2, behind: 1))
        #expect(GitSync.parse("origin/main\t[ahead 3]\n") == .tracking(upstream: "origin/main", ahead: 3, behind: 0))
        #expect(GitSync.parse("origin/main\t[behind 12]\n") == .tracking(upstream: "origin/main", ahead: 0, behind: 12))
        #expect(GitSync.parse("origin/main\t\n") == .tracking(upstream: "origin/main", ahead: 0, behind: 0))
    }

    @Test func recognisesMissingAndGoneUpstreams() {
        #expect(GitSync.parse("\t\n") == .unpublished)
        #expect(GitSync.parse("origin/feature/x\t[gone]\n") == .gone(upstream: "origin/feature/x"))
        // An unborn or unknown branch: for-each-ref prints nothing.
        #expect(GitSync.parse("") == nil)
    }

    @Test func buildsArgumentsForOneBranch() {
        #expect(GitSync.arguments(branch: "feature/x").last == "refs/heads/feature/x")
    }

    @Test func syncPullsAndPushesOnlyWithCommitsToSend() {
        #expect(GitSync.tracking(upstream: "origin/main", ahead: 0, behind: 4).syncCommand(remote: "origin")
                == ["git", "pull", "--ff-only"])
        #expect(GitSync.tracking(upstream: "origin/main", ahead: 1, behind: 0).syncCommand(remote: "origin")
                == ["/bin/sh", "-c", "git pull --ff-only && git push"])
        #expect(GitSync.unpublished.syncCommand(remote: "upstream")
                == ["git", "push", "--set-upstream", "upstream", "HEAD"])
    }

    @Test func prefersOriginWhenPublishing() {
        #expect(GitSync.publishRemote(fromRemoteList: "backup\norigin\n") == "origin")
        #expect(GitSync.publishRemote(fromRemoteList: "backup\nmirror\n") == "backup")
        #expect(GitSync.publishRemote(fromRemoteList: "") == nil)
    }
}
