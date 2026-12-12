import Foundation
import Testing
@testable import MeridianCore

@Suite struct SearchPathTests {
    @Test func loginShellComesFirstThenCaller() {
        let merged = SearchPath.merge(["/opt/homebrew/bin:/usr/bin", "/Users/me/bin:/usr/bin"], fallback: [])
        #expect(merged == ["/opt/homebrew/bin", "/usr/bin", "/Users/me/bin"])
    }

    @Test func fallbacksAreAppendedOnce() {
        let merged = SearchPath.merge(["/usr/bin"], fallback: ["/usr/bin", "/bin"])
        #expect(merged == ["/usr/bin", "/bin"])
    }

    @Test func missingPathsUseFallbacksOnly() {
        #expect(SearchPath.merge([nil, nil]) == SearchPath.fallback)
    }

    @Test func dropsEmptyRelativeAndTrailingSlashEntries() {
        let merged = SearchPath.merge(["::bin:/usr/local/bin/: /opt/x :/usr/local/bin"], fallback: [])
        #expect(merged == ["/usr/local/bin", "/opt/x"])
    }

    @Test func resolvesFirstExecutableMatch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A non-executable file with the tool's name is skipped.
        let decoy = dir.appendingPathComponent("sh")
        try Data("not a program".utf8).write(to: decoy)

        #expect(SearchPath.resolve("sh", in: [dir.path, "/bin"]) == "/bin/sh")
        #expect(SearchPath.resolve("no-such-tool-meridian", in: ["/bin", "/usr/bin"]) == nil)
    }

    @Test func explicitPathIsCheckedDirectly() {
        #expect(SearchPath.resolve("/bin/sh", in: []) == "/bin/sh")
        #expect(SearchPath.resolve("/bin", in: []) == nil)
    }

    @Test func loginShellFallsBackToZsh() {
        #expect(SearchPath.loginShell(environment: [:]) == "/bin/zsh")
        #expect(SearchPath.loginShell(environment: ["SHELL": "/opt/homebrew/bin/fish"]) == "/opt/homebrew/bin/fish")
    }

    @Test func capturesLoginShellPATH() async {
        // /bin/sh -l reads no user profile on macOS, so this is quick and deterministic.
        let path = await SearchPath.captureLoginShellPATH(shell: "/bin/sh")
        #expect(path?.contains("/usr/bin") == true)
    }
}
