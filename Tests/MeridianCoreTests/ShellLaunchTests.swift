import Foundation
import Testing
@testable import MeridianCore

@Suite struct ShellLaunchTests {
    private let base = [
        "HOME": "/Users/test", "PATH": "/usr/bin", "AWS_ACCESS_KEY_ID": "x", "AWS_SECRET_ACCESS_KEY": "y",
        "TERM_SESSION_ID": "abc", "ZDOTDIR": "/Users/test/.config/zsh",
    ]
    private let integration = URL(fileURLWithPath: "/tmp/meridian-integration")

    @Test func zshUsesTheBootstrapAndKeepsTheUsersZDOTDIR() {
        let launch = ShellLaunch.interactiveShell("/bin/zsh", directory: "/repo", base: base, searchPath: "/opt/bin:/usr/bin",
                                                  context: ExecutionContext(awsProfile: "prod", tofuWorkspace: "staging"),
                                                  integrationDirectory: integration)
        let env = launch.environment
        #expect(launch.execName == "-zsh" && launch.arguments.isEmpty)
        #expect(env["ZDOTDIR"] == "/tmp/meridian-integration/zsh")
        #expect(env["MERIDIAN_ORIG_ZDOTDIR"] == "/Users/test/.config/zsh")
        #expect(env["TERM_PROGRAM"] == "Meridian" && env["TERM"] == "xterm-256color")
        #expect(env["PATH"] == "/opt/bin:/usr/bin" && env["PWD"] == "/repo")
        // ADR 0004: the profile applies, credentials go, the viewed workspace
        // stays out of interactive shells, and git may prompt.
        #expect(env["AWS_PROFILE"] == "prod")
        #expect(env["AWS_ACCESS_KEY_ID"] == nil && env["AWS_SECRET_ACCESS_KEY"] == nil)
        #expect(env["TF_WORKSPACE"] == nil && env["GIT_TERMINAL_PROMPT"] == nil)
        #expect(env["TERM_SESSION_ID"] == nil)
    }

    @Test func bashAndFish() {
        let bash = ShellLaunch.interactiveShell("/bin/bash", directory: "/repo", base: base, searchPath: "/usr/bin",
                                                context: ExecutionContext(), integrationDirectory: integration)
        #expect(bash.arguments == ["--rcfile", "/tmp/meridian-integration/bash/meridian.bash", "-i"])
        #expect(bash.execName == "bash")
        #expect(bash.environment["AWS_ACCESS_KEY_ID"] == "x")  // no profile chosen: left alone

        let fish = ShellLaunch.interactiveShell("/opt/homebrew/bin/fish", directory: "/repo", base: base, searchPath: "/usr/bin",
                                                context: ExecutionContext(), integrationDirectory: integration)
        #expect(fish.execName == "-fish")
        #expect(fish.environment["XDG_DATA_DIRS"] == "/tmp/meridian-integration/fish:/usr/local/share:/usr/share")
    }

    @Test func commandsAreQuotedAndGetTheWorkspace() {
        let launch = ShellLaunch.command(["aws", "sso", "login", "--profile", "it's prod"], shell: "/bin/zsh",
                                         directory: "/repo", base: base, searchPath: "/usr/bin",
                                         context: ExecutionContext(awsProfile: "prod", tofuWorkspace: "staging"))
        #expect(launch.arguments == ["-l", "-c", "aws sso login --profile 'it'\\''s prod'"])
        #expect(launch.environment["TF_WORKSPACE"] == "staging")
        #expect(ShellLaunch.quote("") == "''")
        #expect(ShellLaunch.quote("a;b") == "'a;b'")
    }

    @Test func readsOSC7Reports() {
        #expect(ShellLaunch.directory(fromReport: "file://my-mac.local/Users/a/my%20repo", localHost: "my-mac") == "/Users/a/my repo")
        #expect(ShellLaunch.directory(fromReport: "file:///tmp", localHost: "x") == "/tmp")
        #expect(ShellLaunch.directory(fromReport: "/bare/path", localHost: "x") == "/bare/path")
        #expect(ShellLaunch.directory(fromReport: "file://build-box/home/me", localHost: "my-mac") == nil)
    }
}

/// Runs the real shells through the integration with a scratch HOME, so
/// the user's own config is out of the picture: their startup files must
/// still load, and `cd` must report the directory.
@Suite struct ShellIntegrationLiveTests {
    private func run(_ launch: ShellLaunch.Launch, _ extra: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = launch.arguments + extra
        process.environment = launch.environment
        process.currentDirectoryURL = launch.environment["PWD"].map { URL(fileURLWithPath: $0) }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private func scratchHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("meridian-home-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("zdot"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("dir with space"), withIntermediateDirectories: true)
        return home
    }

    @Test func zshLoadsUserFilesAndReportsDirectory() throws {
        let home = try scratchHome()
        defer { try? FileManager.default.removeItem(at: home) }
        // The user's files live in a custom ZDOTDIR.
        try "export FROM_ZSHENV=1\n".write(to: home.appendingPathComponent("zdot/.zshenv"), atomically: true, encoding: .utf8)
        try "export FROM_ZSHRC=1\n".write(to: home.appendingPathComponent("zdot/.zshrc"), atomically: true, encoding: .utf8)
        let integration = home.appendingPathComponent("integration")
        try ShellLaunch.install(in: integration)

        let launch = ShellLaunch.interactiveShell(
            "/bin/zsh", directory: home.path,
            base: ["HOME": home.path, "ZDOTDIR": home.appendingPathComponent("zdot").path, "USER": NSUserName()],
            searchPath: "/usr/bin:/bin", context: ExecutionContext(), integrationDirectory: integration)
        let output = try run(launch, ["-i", "-c", "cd 'dir with space'; print -r -- \"env=$FROM_ZSHENV rc=$FROM_ZSHRC zdotdir=$ZDOTDIR\""])
        #expect(output.contains("env=1 rc=1 zdotdir=\(home.path)/zdot"))
        #expect(output.contains("\u{1B}]7;file://"))
        #expect(output.contains("/dir%20with%20space\u{07}"))
    }

    /// The terminal's prompt is the one `.zshrc` sets (ADR 0039): still so
    /// after the integration's hooks have run before the first prompt.
    @Test func zshKeepsTheUsersPrompt() throws {
        let home = try scratchHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try "PS1='mine %3~ > '\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let integration = home.appendingPathComponent("integration")
        try ShellLaunch.install(in: integration)

        let launch = ShellLaunch.interactiveShell(
            "/bin/zsh", directory: home.path, base: ["HOME": home.path, "USER": NSUserName()],
            searchPath: "/usr/bin:/bin", context: ExecutionContext(), integrationDirectory: integration)
        let output = try run(launch, ["-i", "-c", "for hook in $precmd_functions; do $hook; done; print -r -- \"prompt=$PS1\""])
        #expect(output.contains("prompt=mine %3~ > "))
    }

    /// Numbered and hex colours ignore the theme, so they go; named ones
    /// stay (ADR 0044).
    @Test func zshDropsFixedPromptColors() throws {
        let home = try scratchHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try "PS1='%(?.%F{22}%3~ >.%F{red}%3~ >)%f %F{#005f00}x%f '\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let integration = home.appendingPathComponent("integration")
        try ShellLaunch.install(in: integration)

        let launch = ShellLaunch.interactiveShell(
            "/bin/zsh", directory: home.path, base: ["HOME": home.path, "USER": NSUserName()],
            searchPath: "/usr/bin:/bin", context: ExecutionContext(), integrationDirectory: integration)
        let output = try run(launch, ["-i", "-c", "for hook in $precmd_functions; do $hook; done; print -r -- \"prompt=$PS1\""])
        #expect(output.contains("prompt=%(?.%f%3~ >.%F{red}%3~ >)%f %fx%f "))
    }

    @Test func bashReplaysLoginFilesAndReportsDirectory() throws {
        let home = try scratchHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try "export FROM_PROFILE=1\n".write(to: home.appendingPathComponent(".bash_profile"), atomically: true, encoding: .utf8)
        let integration = home.appendingPathComponent("integration")
        try ShellLaunch.install(in: integration)

        let launch = ShellLaunch.interactiveShell(
            "/bin/bash", directory: home.path, base: ["HOME": home.path, "USER": NSUserName()],
            searchPath: "/usr/bin:/bin", context: ExecutionContext(), integrationDirectory: integration)
        let output = try run(launch, ["-c", "cd 'dir with space'; eval \"$PROMPT_COMMAND\"; echo \"profile=$FROM_PROFILE\""])
        #expect(output.contains("profile=1"))
        #expect(output.contains("/dir%20with%20space\u{07}"))
    }

    /// A new tab doesn't rewrite scripts that are already right, but does
    /// replace one that differs (an older app version's).
    @Test func installWritesOnlyWhatChanged() throws {
        let home = try scratchHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let integration = home.appendingPathComponent("integration")
        try ShellLaunch.install(in: integration)
        let files = try FileManager.default.subpathsOfDirectory(atPath: integration.path)
            .map { integration.appendingPathComponent($0) }
            .filter { !$0.hasDirectoryPath && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        #expect(!files.isEmpty)
        let old = Date(timeIntervalSince1970: 1_000_000)
        for file in files { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path) }
        try "stale\n".write(to: files[0], atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: files[0].path)

        try ShellLaunch.install(in: integration)
        // Fresh attributes, not URL resource values, which the URL caches.
        let dates = files.map { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        #expect(dates[0] != old, "the stale script is replaced")
        #expect(dates.dropFirst().allSatisfy { $0 == old }, "the others are left alone")
        #expect(try String(contentsOf: files[0], encoding: .utf8) != "stale\n")
    }
}
