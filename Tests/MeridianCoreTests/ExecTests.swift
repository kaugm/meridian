import Foundation
import Testing
@testable import MeridianCore

/// Runs real system tools (`/bin`, `/usr/bin`), with the login-shell capture
/// replaced by a fixed `PATH` so the tests don't depend on the user's profile.
@Suite struct ExecTests {
    private func makeExec(base: [String: String] = [:]) -> Exec {
        Exec(baseEnvironment: base, loginShellPATH: { "/usr/bin:/bin" })
    }

    /// A program started elsewhere while an `Exec` pipe is open (as the
    /// terminal forks shells) must not keep the pipe's write end: the read
    /// end would then never reach end of file. `posix_spawn` without
    /// `POSIX_SPAWN_CLOEXEC_DEFAULT` inherits descriptors the way `forkpty`
    /// does.
    @Test func pipesAreNotInheritedByOtherPrograms() throws {
        let pipe = Pipe.closingOnExec()
        var pid: pid_t = 0
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("3"), nil]
        defer { arguments.forEach { free($0) } }
        #expect(posix_spawn(&pid, "/bin/sleep", nil, nil, arguments, environ) == 0)
        defer { kill(pid, SIGKILL); waitpid(pid, nil, 0) }

        try pipe.fileHandleForWriting.close()
        let start = ContinuousClock.now
        _ = pipe.fileHandleForReading.readDataToEndOfFile()
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test func runsAndCapturesOutput() async throws {
        let result = try await makeExec().run("echo", ["hello", "world"])
        #expect(result.output == "hello world\n")
        #expect(result.succeeded)
        #expect(result.command == ["/bin/echo", "hello", "world"])
        #expect(result.displayCommand == "echo hello world")
    }

    @Test func appliesExecutionContext() async throws {
        let exec = makeExec(base: ["AWS_SECRET_ACCESS_KEY": "secret-test", "KEEP": "1"])
        let result = try await exec.run("env", context: ExecutionContext(awsProfile: "dev", tofuWorkspace: "stage"))
        let lines = Set(result.output.split(separator: "\n").map(String.init))
        #expect(lines.contains("AWS_PROFILE=dev"))
        #expect(lines.contains("TF_WORKSPACE=stage"))
        #expect(lines.contains("KEEP=1"))
        #expect(!lines.contains { $0.hasPrefix("AWS_SECRET_ACCESS_KEY=") })
        #expect(lines.contains { $0.hasPrefix("PATH=/usr/bin:/bin:") })
    }

    @Test func addsToolEnvironmentAfterTheContext() async throws {
        let exec = makeExec(base: ["TOOLCHAIN_DIR": "/old", "KEEP": "1"])
        let result = try await exec.run("env", options: ExecOptions(environment: ["TOOLCHAIN_DIR": "/new"]))
        let lines = Set(result.output.split(separator: "\n").map(String.init))
        #expect(lines.contains("TOOLCHAIN_DIR=/new"))
        #expect(lines.contains("KEEP=1"))
    }

    @Test func nonZeroExitThrowsWithStderr() async {
        do {
            _ = try await makeExec().run("sh", ["-c", "echo oops >&2; exit 3"])
            Issue.record("expected failure")
        } catch {
            guard case .failed(let result) = error else { Issue.record("wrong error \(error)"); return }
            #expect(result.exitCode == 3)
            #expect(result.stderr == "oops\n")
            #expect(error.details == "oops\n")
            #expect(error.summary.contains("exit code 3"))
        }
    }

    @Test func nonZeroExitCanBeAnAnswer() async throws {
        let result = try await makeExec().run("sh", ["-c", "exit 1"], options: ExecOptions(throwsOnFailure: false))
        #expect(result.exitCode == 1)
        #expect(!result.succeeded)
    }

    @Test func missingToolThrowsToolNotFound() async {
        do {
            _ = try await makeExec().run("meridian-no-such-tool")
            Issue.record("expected failure")
        } catch {
            guard case .toolNotFound(let tool, let searched) = error else { Issue.record("wrong error"); return }
            #expect(tool == "meridian-no-such-tool")
            #expect(searched.first == "/usr/bin")
        }
    }

    @Test func overrideWinsOverSearchPath() async throws {
        let exec = makeExec()
        await exec.setOverrides(["git": "/bin/echo"])
        let result = try await exec.run("git", ["--version"])
        #expect(result.output == "--version\n")
        await exec.setOverrides([:])
        #expect(await exec.locate("echo") == "/bin/echo")
    }

    @Test func callerPATHIsMerged() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("meridian-test-tool")
        try Data("#!/bin/sh\necho from-caller\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)

        let exec = makeExec()
        #expect(await exec.locate("meridian-test-tool") == nil)
        await exec.setCallerPATH(dir.path)
        let result = try await exec.run("meridian-test-tool")
        #expect(result.output == "from-caller\n")
    }

    @Test func writesInputToStdin() async throws {
        let result = try await makeExec().run("cat", options: ExecOptions(input: Data("piped".utf8)))
        #expect(result.output == "piped")
    }

    @Test func runsInDirectory() async throws {
        let result = try await makeExec().run("pwd", in: URL(fileURLWithPath: "/usr"))
        #expect(result.output == "/usr\n")
    }

    @Test func timesOut() async {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            _ = try await makeExec().run("sleep", ["10"], options: ExecOptions(timeout: .milliseconds(200)))
            Issue.record("expected timeout")
        } catch {
            guard case .timedOut = error else { Issue.record("wrong error \(error)"); return }
        }
        #expect(clock.now - start < .seconds(5))
    }

    @Test func cancellationStopsTheProcess() async {
        let exec = makeExec()
        let task = Task { try await exec.run("sleep", ["10"]) }
        try? await Task.sleep(for: .milliseconds(200))
        let clock = ContinuousClock()
        let start = clock.now
        task.cancel()
        let result = await task.result
        #expect(clock.now - start < .seconds(5))
        guard case .failure(let error) = result, case ExecError.cancelled = error else {
            Issue.record("expected cancellation, got \(result)")
            return
        }
    }

    @Test func streamsLinesFromBothPipes() async throws {
        var lines: [OutputLine] = []
        for try await line in makeExec().stream("sh", ["-c", "echo one; echo two >&2; printf three"]) {
            lines.append(line)
        }
        #expect(lines.contains(.stdout("one")))
        #expect(lines.contains(.stderr("two")))
        #expect(lines.contains(.stdout("three")))
        #expect(lines.count == 3)
    }

    @Test func failedStreamThrows() async {
        var seen: [String] = []
        do {
            for try await line in makeExec().stream("sh", ["-c", "echo partial; echo bad >&2; exit 2"]) {
                seen.append(line.text)
            }
            Issue.record("expected failure")
        } catch let error as ExecError {
            guard case .failed(let result) = error else { Issue.record("wrong error"); return }
            #expect(result.exitCode == 2)
            #expect(result.stderr == "bad\n")
        } catch {
            Issue.record("unexpected \(error)")
        }
        #expect(seen.contains("partial"))
    }

    @Test func lineSplitterHandlesSplitChunks() {
        let collected = Lines()
        let splitter = LineSplitter { collected.add($0) }
        splitter.append(.stdout, Data("ab".utf8))
        splitter.append(.stdout, Data("c\r\nd".utf8))
        splitter.append(.stdout, Data("\n\n".utf8))
        splitter.flush()
        #expect(collected.all == [.stdout("abc"), .stdout("d"), .stdout("")])
    }

    /// git's progress rewrites one line with carriage returns; each update
    /// is its own line, and a `\r\n` split across chunks counts once.
    @Test func lineSplitterSplitsOnCarriageReturns() {
        let collected = Lines()
        let splitter = LineSplitter { collected.add($0) }
        splitter.append(.stderr, Data("Receiving:  10%\rReceiving:  50%\r".utf8))
        splitter.append(.stderr, Data("\nReceiving: 100%, done.\r\nnext".utf8))
        splitter.flush()
        #expect(collected.all == [.stderr("Receiving:  10%"), .stderr("Receiving:  50%"),
                                  .stderr("Receiving: 100%, done."), .stderr("next")])
    }
}

/// Collects lines from the splitter's `@Sendable` callback.
private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [OutputLine] = []
    func add(_ line: OutputLine) { lock.withLock { lines.append(line) } }
    var all: [OutputLine] { lock.withLock { lines } }
}

/// The login-shell `PATH` remembered between launches (Phase 13): tools
/// run at once with it, and the fresh capture replaces it.
@Suite struct RememberedPATHTests {
    /// A capture that answers only when the test says so.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String?, Never>?
        private var answer: String??

        func wait() async -> String? {
            await withCheckedContinuation { continuation in
                lock.lock()
                if let answer { lock.unlock(); continuation.resume(returning: answer); return }
                self.continuation = continuation
                lock.unlock()
            }
        }

        func open(_ value: String?) {
            lock.lock()
            answer = .some(value)
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
        }
    }

    private final class Saved: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func append(_ value: String) { lock.lock(); values.append(value); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
    }

    @Test func usesTheRememberedPATHBeforeTheShellAnswers() async {
        let gate = Gate()
        let saved = Saved()
        let exec = Exec(baseEnvironment: [:], loginShellPATH: { await gate.wait() },
                        rememberedPATH: .init(load: { "/remembered/bin" }, save: { saved.append($0) }))
        #expect(await exec.searchPath().first == "/remembered/bin")

        gate.open("/fresh/bin")
        // The capture finishes on the actor; ask until it has.
        var path: [String] = []
        for _ in 0..<100 {
            path = await exec.searchPath()
            if path.first == "/fresh/bin" { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(path.first == "/fresh/bin")
        #expect(!path.contains("/remembered/bin"))
        #expect(saved.all == ["/fresh/bin"])
    }

    @Test func withoutARememberedPATHItWaitsForTheShell() async {
        let gate = Gate()
        let exec = Exec(baseEnvironment: [:], loginShellPATH: { await gate.wait() },
                        rememberedPATH: .init(load: { nil }, save: { _ in }))
        Task { try? await Task.sleep(for: .milliseconds(50)); gate.open("/fresh/bin") }
        #expect(await exec.searchPath().first == "/fresh/bin")
    }

    @Test func aFailedCaptureKeepsTheRememberedPATH() async {
        let exec = Exec(baseEnvironment: [:], loginShellPATH: { nil },
                        rememberedPATH: .init(load: { "/remembered/bin" }, save: { _ in Issue.record("nothing to save") }))
        await exec.warmUp()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await exec.searchPath().first == "/remembered/bin")
    }
}
