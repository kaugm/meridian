import Foundation
import Testing
@testable import MeridianCore

/// Meridian plans and never applies (REQUIREMENTS, OpenTofu; ADR 0029).
/// These tests fail if `Exec` would ever run `tofu apply`, or if a source
/// file grows an `apply` argument.
@Suite struct CommandGuardTests {
    /// A folder with a fake `tofu` that leaves a marker file whenever it
    /// runs, so a test can tell whether anything was launched at all.
    private func fakeTofu() throws -> (folder: URL, marker: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = folder.appendingPathComponent("ran")
        for name in ["tofu", "terraform"] {
            let tool = folder.appendingPathComponent(name)
            try Data("#!/bin/sh\necho \"$@\" >> '\(marker.path)'\n".utf8).write(to: tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }
        return (folder, marker)
    }

    private func makeExec(_ folder: URL) -> Exec {
        Exec(baseEnvironment: [:], loginShellPATH: { folder.path + ":/usr/bin:/bin" })
    }

    @Test func refusesApplyAndDestroy() {
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["apply"]) != nil)
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["apply", "-auto-approve", "plan.tfplan"]) != nil)
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["-chdir=envs/prod", "apply"]) != nil)
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["destroy"]) != nil)
        #expect(CommandGuard.refusal(tool: "/opt/homebrew/bin/tofu", arguments: ["apply"]) != nil)
        #expect(CommandGuard.refusal(tool: "terraform", arguments: ["apply"]) != nil)
        #expect(CommandGuard.refusal(command: ["tofu", "apply"]) != nil)
    }

    @Test func allowsEverythingElse() {
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["plan", "-out=/tmp/p", "-destroy"]) == nil)
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["show", "-json", "apply"]) == nil)
        #expect(CommandGuard.refusal(tool: "tofu", arguments: ["validate", "-json"]) == nil)
        #expect(CommandGuard.refusal(tool: "tofu", arguments: []) == nil)
        // git apply is hunk staging (Phase 12), not infrastructure.
        #expect(CommandGuard.refusal(tool: "git", arguments: ["apply", "--cached"]) == nil)
        #expect(CommandGuard.refusal(command: []) == nil)
    }

    /// The guarantee itself: asking `Exec` to run `tofu apply`, in any of
    /// its forms, throws before anything is launched.
    @Test func execNeverRunsTofuApply() async throws {
        let (folder, marker) = try fakeTofu()
        defer { try? FileManager.default.removeItem(at: folder) }
        let exec = makeExec(folder)
        // The fake works, so a missing marker below means "not run".
        _ = try await exec.run("tofu", ["version"])
        #expect(FileManager.default.fileExists(atPath: marker.path))
        try FileManager.default.removeItem(at: marker)

        for arguments in [["apply"], ["apply", "-auto-approve"], ["-chdir=x", "apply"], ["destroy", "-auto-approve"]] {
            for tool in ["tofu", "terraform", folder.appendingPathComponent("tofu").path] {
                do {
                    _ = try await exec.run(tool, arguments)
                    Issue.record("\(tool) \(arguments) ran")
                } catch {
                    guard case .launchFailed(_, let reason) = error else {
                        Issue.record("wrong error \(error)")
                        continue
                    }
                    #expect(reason.contains("never runs"))
                }
                var streamFailed = false
                do {
                    for try await _ in exec.stream(tool, arguments) {}
                } catch {
                    streamFailed = true
                }
                #expect(streamFailed)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path), "a refused command was launched")
    }

    /// The source tree has no `"apply"` or `"destroy"` argument outside the
    /// guard itself, so no feature builds an apply command line. Display
    /// words ("destroy" as a label) don't sit in an argument list and don't
    /// match. Git's hunk staging (`git apply`) is allowed in MeridianGit.
    @Test func noSourceFileBuildsAnApplyCommand() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let pattern = try Regex(#"[\[,(]\s*"(apply|destroy)"\s*[,\])]"#)
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var checked = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let relative = url.path.replacingOccurrences(of: sources.path + "/", with: "")
            if relative == "MeridianCore/CommandGuard.swift" || relative.hasPrefix("MeridianGit/") { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            checked += 1
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.contains(pattern) {
                Issue.record("\(relative):\(number + 1) passes apply/destroy as an argument: \(line)")
            }
        }
        #expect(checked > 50)
    }
}

// MARK: - SIGINT first

@Suite struct ExecInterruptTests {
    /// With `interruptGrace`, cancelling sends SIGINT first: a program that
    /// traps it gets to clean up (as tofu releases its state lock).
    @Test func cancellationInterruptsFirst() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("interrupt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("interrupted")
        let script = folder.appendingPathComponent("slow")
        // Perl rather than sh: a shell started with SIGINT ignored (as
        // under the test runner) can't trap it; Perl installs its handler.
        try Data("""
        #!/usr/bin/perl
        $| = 1;
        $SIG{INT} = sub { open(my $f, '>', '\(marker.path)'); print $f "yes"; close($f); exit 130; };
        print "started\\n";
        open(my $r, '>', '\(marker.path).ready'); close($r);
        sleep 1 for 1..10;
        """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let exec = Exec(baseEnvironment: [:], loginShellPATH: { "/usr/bin:/bin" })
        let task = Task {
            var lines: [String] = []
            for try await line in exec.stream(script.path, options: ExecOptions(timeout: nil, interruptGrace: .seconds(5))) {
                lines.append(line.text)
            }
            return lines
        }
        // Cancel once the handler is installed (startup is slow under load).
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker.path + ".ready") {
            try await Task.sleep(for: .milliseconds(50))
        }
        task.cancel()
        _ = try? await task.value
        for _ in 0..<30 where !FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }
}

// MARK: - ANSI

@Suite struct ANSITextTests {
    @Test func readsTofuColours() {
        var style = ANSIText.Style.plain
        let runs = ANSIText.parse("\u{1B}[0m\u{1B}[1m  # aws_s3_bucket.logs\u{1B}[0m will be \u{1B}[1m\u{1B}[31mdestroyed\u{1B}[0m",
                                  style: &style)
        #expect(runs == [
            ANSIText.Run("  # aws_s3_bucket.logs", ANSIText.Style(bold: true)),
            ANSIText.Run(" will be "),
            ANSIText.Run("destroyed", ANSIText.Style(foreground: 1, bold: true)),
        ])
        #expect(style == .plain)
    }

    @Test func carriesStyleAcrossLines() {
        var style = ANSIText.Style.plain
        _ = ANSIText.parse("\u{1B}[32m+ create", style: &style)
        #expect(style.foreground == 2)
        let next = ANSIText.parse("still green", style: &style)
        #expect(next == [ANSIText.Run("still green", ANSIText.Style(foreground: 2))])
    }

    @Test func readsBrightAnd256Colours() {
        var style = ANSIText.Style.plain
        _ = ANSIText.parse("\u{1B}[91m", style: &style)
        #expect(style.foreground == 9)
        _ = ANSIText.parse("\u{1B}[38;5;208mx", style: &style)
        #expect(style.foreground == 208)
        _ = ANSIText.parse("\u{1B}[38;2;1;2;3;1mx", style: &style)
        #expect(style.foreground == 208 && style.bold)
        _ = ANSIText.parse("\u{1B}[39;22m", style: &style)
        #expect(style == .plain)
    }

    @Test func dropsOtherEscapes() {
        #expect(ANSIText.strip("\u{1B}]0;title\u{07}a\u{1B}[2Kb\u{1B}[1;31mc\u{1B}[m") == "abc")
        #expect(ANSIText.strip("plain") == "plain")
        // An unfinished sequence at the end is dropped, not shown.
        #expect(ANSIText.strip("x\u{1B}[3") == "x")
    }
}

// MARK: - Shell lines

@Suite struct CommandGuardShellLineTests {
    /// The command palette's `$` types lines into a shell (ADR 0032): an
    /// apply anywhere in the line is refused, however it is wrapped.
    @Test func refusesApplyInsideAShellLine() {
        for line in ["tofu apply", "cd envs/prod && tofu apply -auto-approve", "tofu plan; terraform destroy",
                     "TF_LOG=debug tofu apply", "env AWS_PROFILE=prod tofu -chdir=x apply",
                     "time tofu apply | tee out", "ls\ntofu apply"] {
            #expect(CommandGuard.refusal(shellLine: line) != nil, "\(line)")
        }
    }

    @Test func allowsEverythingElse() {
        for line in ["tofu plan", "ls -la", "git apply patch.diff", "echo apply", "tofu show -json apply",
                     "", "AWS_PROFILE=dev aws sts get-caller-identity"] {
            #expect(CommandGuard.refusal(shellLine: line) == nil, "\(line)")
        }
    }
}
