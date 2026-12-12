import Testing
@testable import MeridianCore

@Suite struct ExecutionContextTests {
    private let base = [
        "HOME": "/Users/me",
        "PATH": "/usr/bin:/bin",
        "AWS_ACCESS_KEY_ID": "AKIA-test",
        "AWS_SECRET_ACCESS_KEY": "secret-test",
        "AWS_SESSION_TOKEN": "token-test",
        "AWS_REGION": "eu-west-1",
    ]

    @Test func profileSetStripsCredentialVariables() {
        let env = ExecutionContext(awsProfile: "prod-admin").environment(base: base, searchPath: "/x")
        #expect(env["AWS_PROFILE"] == "prod-admin")
        #expect(env["AWS_ACCESS_KEY_ID"] == nil)
        #expect(env["AWS_SECRET_ACCESS_KEY"] == nil)
        #expect(env["AWS_SESSION_TOKEN"] == nil)
        // Non-credential AWS settings still apply.
        #expect(env["AWS_REGION"] == "eu-west-1")
        #expect(env["HOME"] == "/Users/me")
    }

    @Test func noProfileLeavesEnvironmentAlone() {
        let env = ExecutionContext().environment(base: base, searchPath: "/x")
        #expect(env["AWS_PROFILE"] == nil)
        #expect(env["AWS_ACCESS_KEY_ID"] == "AKIA-test")
        #expect(env["TF_WORKSPACE"] == nil)
    }

    @Test func emptyProfileAndWorkspaceCountAsUnset() {
        let context = ExecutionContext(awsProfile: "", tofuWorkspace: "")
        #expect(context.awsProfile == nil)
        #expect(context.tofuWorkspace == nil)
    }

    @Test func tofuWorkspaceSetsTFWorkspace() {
        let env = ExecutionContext(tofuWorkspace: "staging").environment(base: base, searchPath: "/x")
        #expect(env["TF_WORKSPACE"] == "staging")
    }

    @Test func pathIsReplacedBySearchPath() {
        let env = ExecutionContext().environment(base: base, searchPath: "/opt/homebrew/bin:/usr/bin")
        #expect(env["PATH"] == "/opt/homebrew/bin:/usr/bin")
    }

    @Test func gitNeverPrompts() {
        let env = ExecutionContext().environment(base: [:], searchPath: "/x")
        #expect(env["GIT_TERMINAL_PROMPT"] == "0")
        #expect(env["GIT_OPTIONAL_LOCKS"] == nil)
    }

    @Test func backgroundGitReadsSkipOptionalLocks() {
        let env = ExecutionContext().environment(base: [:], searchPath: "/x", purpose: .gitBackgroundRead)
        #expect(env["GIT_OPTIONAL_LOCKS"] == "0")
    }

    @Test func reportsCredentialNamesOnly() {
        let names = ExecutionContext.credentialVariableNames(in: base.keys)
        #expect(names == ["AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN"])
    }
}
