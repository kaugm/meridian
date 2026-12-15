import Foundation
import os

/// The one way Meridian runs command-line tools (ARCHITECTURE §3, ADR 0004).
///
/// Every git, tofu and aws call goes through here so that three things are
/// true everywhere: the tool is found on the user's real `PATH` (not the
/// minimal one a Finder-launched app gets), the window's `ExecutionContext`
/// is applied, and a slow or stuck command can be cancelled or timed out.
/// Feature services (`GitService`, `TofuService`, `AWSService`) are thin
/// layers over `run` and `stream`.
///
/// Interactive commands (`aws sso login`, prompts for passphrases) do not
/// belong here: they run in an embedded terminal tab (Phase 05) so the user
/// can answer them.
public actor Exec {
    /// The app's instance, which remembers the login shell's `PATH`
    /// between launches. Tests make their own.
    public static let shared = Exec(rememberedPATH: .file)

    /// Where the last captured login-shell `PATH` is kept between launches.
    /// Capturing it runs the user's shell profile, which can take a few
    /// hundred milliseconds; every command at launch used to wait for that
    /// (the file tree's first rows wait on git). With a remembered value,
    /// tools run at once and the fresh capture replaces it in the
    /// background (Phase 13).
    public struct RememberedPATH: Sendable {
        public var load: @Sendable () -> String?
        public var save: @Sendable (String) -> Void

        public init(load: @escaping @Sendable () -> String?, save: @escaping @Sendable (String) -> Void) {
            self.load = load
            self.save = save
        }

        /// `login-path.txt` in the app's support folder.
        public static let file = RememberedPATH(
            load: {
                (try? String(contentsOf: AppPaths.loginPATHFile, encoding: .utf8))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .flatMap { $0.isEmpty ? nil : $0 }
            },
            save: { path in
                // Unchanged since last launch (the usual case): no write.
                if (try? Data(contentsOf: AppPaths.loginPATHFile)) == Data(path.utf8) { return }
                try? FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
                try? Data(path.utf8).write(to: AppPaths.loginPATHFile, options: .atomic)
            }
        )
    }

    private static let log = Logger(subsystem: "dev.meridian.app", category: "exec")
    private static let signposter = OSSignposter(subsystem: "dev.meridian.app", category: "exec")

    private let baseEnvironment: [String: String]
    private let loginShellPATH: @Sendable () async -> String?
    private let rememberedPATH: RememberedPATH?

    private var loginPATHTask: Task<String?, Never>?
    /// The best login-shell `PATH` known: remembered from the last launch
    /// until the fresh capture is in.
    private var loginPATH: String?
    /// The current capture has finished (or there is nothing to wait for).
    private var hasFreshLoginPATH = false
    /// Bumped by each capture, so a late, superseded one is ignored.
    private var captureGeneration = 0
    private var callerPATH: String?
    private var overrides: [String: String] = [:]
    private var cachedSearchPath: [String]?
    private var resolved: [String: String] = [:]

    /// - Parameters:
    ///   - baseEnvironment: the environment children start from (the app's own).
    ///   - loginShellPATH: how to ask the login shell for its `PATH`; tests
    ///     pass a fixed value instead of running a shell.
    ///   - rememberedPATH: where to keep the captured `PATH` between
    ///     launches; nil (tests) always waits for the capture.
    public init(
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        loginShellPATH: @escaping @Sendable () async -> String? = { await SearchPath.captureLoginShellPATH() },
        rememberedPATH: RememberedPATH? = nil
    ) {
        self.baseEnvironment = baseEnvironment
        self.loginShellPATH = loginShellPATH
        self.rememberedPATH = rememberedPATH
    }

    // MARK: Configuration

    /// Starts the login-shell `PATH` capture now rather than on the first
    /// command, so it is usually ready before anything needs it. The app
    /// calls this at launch. A remembered `PATH` is used until it is in.
    public func warmUp() {
        guard loginPATHTask == nil else { return }
        loginPATH = rememberedPATH?.load()
        startCapture()
    }

    /// Asks the login shell for its `PATH` again, after the user changed
    /// their shell profile (Settings › Tools › Reload). Commands wait for
    /// this capture: the user asked for the new value.
    public func reloadSearchPath() {
        loginPATH = nil
        cachedSearchPath = nil
        resolved.removeAll()
        startCapture()
    }

    private func startCapture() {
        captureGeneration += 1
        let generation = captureGeneration
        hasFreshLoginPATH = false
        let capture = loginShellPATH
        loginPATHTask = Task {
            let fresh = await capture()
            self.captured(fresh, generation: generation)
            return fresh
        }
    }

    /// A capture finished: it replaces the remembered value (and is kept
    /// for next launch). When it differs, cached lookups start over.
    private func captured(_ fresh: String?, generation: Int) {
        guard generation == captureGeneration else { return }
        hasFreshLoginPATH = true
        guard let fresh else { return }
        rememberedPATH?.save(fresh)
        guard fresh != loginPATH else { return }
        loginPATH = fresh
        cachedSearchPath = nil
        resolved.removeAll()
    }

    /// Merges in the `PATH` of the shell that ran `mrd`.
    public func setCallerPATH(_ path: String?) {
        guard path != callerPATH else { return }
        callerPATH = path
        cachedSearchPath = nil
        resolved.removeAll()
    }

    /// Per-tool paths from Settings › Tools, keyed by tool name. An empty
    /// value means "search the path".
    public func setOverrides(_ overrides: [String: String]) {
        let cleaned = overrides.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        guard cleaned != self.overrides else { return }
        self.overrides = cleaned
        resolved.removeAll()
    }

    // MARK: Resolution

    /// The directories searched for tools, highest priority first. Waits
    /// for the login shell only when there is no remembered `PATH`.
    public func searchPath() async -> [String] {
        if let cachedSearchPath { return cachedSearchPath }
        warmUp()
        while loginPATH == nil, !hasFreshLoginPATH, let task = loginPATHTask {
            _ = await task.value
            // A reload may have started a newer capture meanwhile.
            if task == loginPATHTask { break }
        }
        if let cachedSearchPath { return cachedSearchPath }
        let merged = SearchPath.merge([loginPATH, callerPATH])
        cachedSearchPath = merged
        return merged
    }

    /// The absolute path of `tool`, or nil if it cannot be found. Lookups are
    /// cached until the search path or overrides change.
    public func locate(_ tool: String) async -> String? {
        if let path = resolved[tool] { return path }
        let found: String?
        if let override = overrides[tool] {
            found = SearchPath.resolve(override, in: [])
        } else {
            found = SearchPath.resolve(tool, in: await searchPath())
        }
        if let found { resolved[tool] = found }
        return found
    }

    /// Like `locate`, but throws the `toolNotFound` error the UI turns into
    /// an install hint.
    public func resolve(_ tool: String) async throws(ExecError) -> String {
        if let path = await locate(tool) { return path }
        let searched: [String]
        if let override = overrides[tool] {
            searched = [override]
        } else {
            searched = await searchPath()
        }
        throw .toolNotFound(tool: tool, searchPath: searched)
    }

    // MARK: Running

    /// Runs `tool` with `arguments` and waits for it to exit.
    ///
    /// Cancelling the calling task stops the process (SIGTERM, then SIGKILL)
    /// and throws `ExecError.cancelled`. A non-zero exit throws
    /// `ExecError.failed` unless `options.throwsOnFailure` is off.
    public func run(
        _ tool: String,
        _ arguments: [String] = [],
        in directory: URL? = nil,
        context: ExecutionContext = ExecutionContext(),
        options: ExecOptions = ExecOptions()
    ) async throws(ExecError) -> ExecResult {
        let (runner, command) = try await prepare(tool, arguments, directory, context, options)
        let collected = Collected()
        let exit = try await launch(runner, command: command, timeout: options.timeout,
                                    interruptGrace: options.interruptGrace) { stream, data in
            collected.append(stream, data)
        }
        let result = ExecResult(
            command: command,
            exitCode: exit.status,
            exitedNormally: exit.exitedNormally,
            stdout: collected.stdout,
            stderr: String(decoding: collected.stderr, as: UTF8.self),
            duration: exit.duration
        )
        try Self.check(exit, result: result, options: options)
        return result
    }

    /// Runs `tool` and yields its output line by line as it is written, for
    /// long commands whose progress the user watches (`tofu plan`, `git push`).
    ///
    /// The stream finishes when the process exits; a non-zero exit finishes
    /// it with `ExecError.failed` (carrying the last 64 KB of stderr).
    /// Cancelling the consuming task, or dropping the stream, stops the process.
    public nonisolated func stream(
        _ tool: String,
        _ arguments: [String] = [],
        in directory: URL? = nil,
        context: ExecutionContext = ExecutionContext(),
        options: ExecOptions = ExecOptions(timeout: nil)
    ) -> AsyncThrowingStream<OutputLine, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do throws(ExecError) {
                    let (runner, command) = try await self.prepare(tool, arguments, directory, context, options)
                    let splitter = LineSplitter { continuation.yield($0) }
                    let exit = try await self.launch(runner, command: command, timeout: options.timeout,
                                                     interruptGrace: options.interruptGrace) { stream, data in
                        splitter.append(stream, data)
                    }
                    splitter.flush()
                    let result = ExecResult(
                        command: command,
                        exitCode: exit.status,
                        exitedNormally: exit.exitedNormally,
                        stdout: Data(),
                        stderr: splitter.stderrTail,
                        duration: exit.duration
                    )
                    try Self.check(exit, result: result, options: options)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Internals

    /// How a launch ended, with its duration.
    private struct Finished: Sendable {
        let status: Int32
        let exitedNormally: Bool
        let stopCause: RunningProcess.StopCause?
        let duration: Duration
    }

    /// Resolves the tool and builds the process, without starting it.
    private func prepare(
        _ tool: String, _ arguments: [String], _ directory: URL?,
        _ context: ExecutionContext, _ options: ExecOptions
    ) async throws(ExecError) -> (RunningProcess, [String]) {
        // Checked before resolving, so a refused command never even looks
        // for its tool (ADR 0029).
        if let reason = CommandGuard.refusal(tool: tool, arguments: arguments) {
            Self.log.error("refused \(tool, privacy: .public) \(arguments.first ?? "", privacy: .public)")
            throw .launchFailed(command: [tool] + arguments, reason: reason)
        }
        let executable = try await resolve(tool)
        let environment = context.environment(
            base: baseEnvironment,
            searchPath: await searchPath().joined(separator: ":"),
            purpose: options.purpose
        ).merging(options.environment) { _, extra in extra }
        let runner = RunningProcess(
            executable: executable,
            arguments: arguments,
            directory: directory,
            environment: environment,
            input: options.input
        )
        return (runner, [executable] + arguments)
    }

    /// Starts `runner`, enforces the timeout and cancellation, and waits for
    /// it to finish. Not actor-isolated work: the actor stays free for other
    /// calls while a process runs.
    private nonisolated func launch(
        _ runner: RunningProcess,
        command: [String],
        timeout: Duration?,
        interruptGrace: Duration?,
        onOutput: @escaping @Sendable (RunningProcess.Stream, Data) -> Void
    ) async throws(ExecError) -> Finished {
        let tool = (command[0] as NSString).lastPathComponent
        let interval = Self.signposter.beginInterval("exec", id: Self.signposter.makeSignpostID(), "\(tool, privacy: .public)")
        let clock = ContinuousClock()
        let start = clock.now

        let timer = timeout.map { timeout in
            Task.detached {
                try await Task.sleep(for: timeout)
                runner.stop(.timedOut, interruptGrace: interruptGrace)
            }
        }
        defer { timer?.cancel() }

        let outcome: Result<RunningProcess.Exit, ExecError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                do {
                    try runner.start(onOutput: onOutput) { exit in
                        continuation.resume(returning: .success(exit))
                    }
                } catch {
                    continuation.resume(returning: .failure(.launchFailed(command: command, reason: error.localizedDescription)))
                }
            }
        } onCancel: {
            runner.stop(.cancelled, interruptGrace: interruptGrace)
        }

        let duration = clock.now - start
        switch outcome {
        case .success(let exit):
            Self.signposter.endInterval("exec", interval, "exit \(exit.status)")
            Self.log.debug("\(tool, privacy: .public) exited \(exit.status) in \(duration, privacy: .public)")
            return Finished(status: exit.status, exitedNormally: exit.exitedNormally,
                            stopCause: exit.stopCause, duration: duration)
        case .failure(let error):
            Self.signposter.endInterval("exec", interval, "launch failed")
            Self.log.error("\(tool, privacy: .public) failed to launch")
            throw error
        }
    }

    /// Turns a stop or non-zero exit into the matching error.
    private static func check(_ exit: Finished, result: ExecResult, options: ExecOptions) throws(ExecError) {
        switch exit.stopCause {
        case .cancelled:
            throw .cancelled
        case .timedOut:
            throw .timedOut(command: result.command, after: options.timeout ?? .zero, stderr: result.stderr)
        case nil:
            if options.throwsOnFailure && !result.succeeded { throw .failed(result) }
        }
    }
}

// MARK: - Output collection

/// Accumulates a process's output for `Exec.run`. Chunks arrive on pipe
/// threads, hence the lock.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func append(_ stream: RunningProcess.Stream, _ data: Data) {
        lock.withLock {
            switch stream {
            case .stdout: out.append(data)
            case .stderr: err.append(data)
            }
        }
    }

    var stdout: Data { lock.withLock { out } }
    var stderr: Data { lock.withLock { err } }
}

/// Splits chunks into lines for `Exec.stream`, keeping each stream's partial
/// last line until its terminator arrives. A lone carriage return ends a
/// line too: progress output (`git fetch --progress`) rewrites one line with
/// `\r`, and each update should reach the UI as it happens. `\r\n` counts
/// once. Splitting on these bytes is safe for UTF-8, which never uses them
/// inside a multi-byte character.
final class LineSplitter: @unchecked Sendable {
    /// How much stderr is kept for the error a failed stream ends with.
    static let stderrTailLimit = 64 * 1024

    private let lock = NSLock()
    private let emit: @Sendable (OutputLine) -> Void
    private var pending: [RunningProcess.Stream: Data] = [:]
    /// Streams whose last line ended in `\r`, so a `\n` that follows (maybe
    /// in the next chunk) belongs to it and doesn't start an empty line.
    private var endedWithReturn: Set<RunningProcess.Stream> = []
    private var tail = Data()

    init(emit: @escaping @Sendable (OutputLine) -> Void) {
        self.emit = emit
    }

    /// Adds a chunk and emits every complete line in it.
    func append(_ stream: RunningProcess.Stream, _ data: Data) {
        let lines: [OutputLine] = lock.withLock {
            if stream == .stderr {
                tail.append(data)
                if tail.count > Self.stderrTailLimit { tail = tail.suffix(Self.stderrTailLimit) }
            }
            var buffer = pending[stream, default: Data()]
            buffer.append(data)
            if endedWithReturn.contains(stream), let first = buffer.first {
                if first == 0x0A { buffer = buffer.dropFirst() }
                endedWithReturn.remove(stream)
            }
            var result: [OutputLine] = []
            while let end = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                result.append(Self.line(buffer[buffer.startIndex..<end], stream))
                var next = buffer.index(after: end)
                if buffer[end] == 0x0D {
                    if next == buffer.endIndex {
                        endedWithReturn.insert(stream)
                    } else if buffer[next] == 0x0A {
                        next = buffer.index(after: next)
                    }
                }
                buffer = buffer[next...]
            }
            pending[stream] = Data(buffer)
            return result
        }
        lines.forEach(emit)
    }

    /// Emits any unterminated last lines.
    func flush() {
        let lines: [OutputLine] = lock.withLock {
            let rest = [RunningProcess.Stream.stdout, .stderr].compactMap { stream -> OutputLine? in
                guard let data = pending[stream], !data.isEmpty else { return nil }
                return Self.line(data, stream)
            }
            pending.removeAll()
            endedWithReturn.removeAll()
            return rest
        }
        lines.forEach(emit)
    }

    /// The last `stderrTailLimit` bytes of stderr.
    var stderrTail: String { lock.withLock { String(decoding: tail, as: UTF8.self) } }

    private static func line(_ bytes: Data, _ stream: RunningProcess.Stream) -> OutputLine {
        let text = String(decoding: bytes, as: UTF8.self)
        return stream == .stdout ? .stdout(text) : .stderr(text)
    }
}
