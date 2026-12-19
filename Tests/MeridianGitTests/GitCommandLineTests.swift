import Testing
@testable import MeridianGit

@Suite struct GitCommandLineTests {
    @Test func everydayCommandsUseThePane() {
        #expect(GitCommandLine("add .") == .stageAll)
        #expect(GitCommandLine("git add -A") == .stageAll)
        #expect(GitCommandLine("push") == .push)
        #expect(GitCommandLine("pull") == .pull)
        #expect(GitCommandLine("fetch") == .fetch)
    }

    @Test func commitMessagesQuotedOrNot() {
        #expect(GitCommandLine("commit -m \"fix the vpc\"") == .commit(message: "fix the vpc"))
        #expect(GitCommandLine("commit -m fix the vpc") == .commit(message: "fix the vpc"))
        #expect(GitCommandLine("commit --message=x") == .run(["commit", "--message=x"]))
        #expect(GitCommandLine("commit -am fix it") == .run(["commit", "-am", "fix it"]))
        #expect(GitCommandLine("commit -m \"\"") == .run(["commit", "-m", ""]))
    }

    @Test func everythingElseRunsAsTyped() {
        #expect(GitCommandLine("push origin main") == .run(["push", "origin", "main"]))
        #expect(GitCommandLine("add src/main.tf") == .run(["add", "src/main.tf"]))
        #expect(GitCommandLine("log --oneline -5") == .run(["log", "--oneline", "-5"]))
        #expect(GitCommandLine("") == nil)
        #expect(GitCommandLine("git") == nil)
    }

    @Test func tellsCommandsFromCommitsToFind() {
        for text in ["push origin main", "git st", "--version", "cherry-pick abc1234"] {
            #expect(GitCommandLine.isCommand(text), "\(text)")
        }
        for text in ["fix the vpc", "3c176bf", "", "Add the module"] {
            #expect(!GitCommandLine.isCommand(text), "\(text)")
        }
    }
}
