import Foundation

/// The outcome of a finished command, as `Exec.run` returns it.
public struct ExecResult: Sendable {
    /// The command as it was run: the resolved tool path, then the arguments.
    public let command: [String]
    /// The exit status (or the signal number when `exitedNormally` is false).
    public let exitCode: Int32
    /// False when the process was killed by a signal.
    public let exitedNormally: Bool
    /// Everything written to stdout. Kept as `Data` because some callers parse
    /// bytes (`-z` output, JSON) and should not pay for a String first.
    public let stdout: Data
    /// Everything written to stderr, decoded leniently as UTF-8.
    public let stderr: String
    /// Wall-clock time from launch to exit.
    public let duration: Duration

    public init(command: [String], exitCode: Int32, exitedNormally: Bool = true,
                stdout: Data, stderr: String, duration: Duration) {
        self.command = command
        self.exitCode = exitCode
        self.exitedNormally = exitedNormally
        self.stdout = stdout
        self.stderr = stderr
        self.duration = duration
    }

    /// stdout decoded leniently as UTF-8.
    public var output: String { String(decoding: stdout, as: UTF8.self) }
    /// Whether the command exited with status 0.
    public var succeeded: Bool { exitedNormally && exitCode == 0 }
    /// The command line for display (`git status --porcelain=v2`), with the
    /// tool shown by name rather than full path.
    public var displayCommand: String { ExecResult.displayCommand(command) }

    /// Joins a command for display, quoting arguments a shell would split.
    public static func displayCommand(_ command: [String]) -> String {
        guard let first = command.first else { return "" }
        let tool = (first as NSString).lastPathComponent
        return ([tool] + command.dropFirst().map(quote)).joined(separator: " ")
    }

    private static func quote(_ argument: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,@%+"))
        if !argument.isEmpty && argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// One line of a streamed command's output (`Exec.stream`), without its
/// trailing newline.
public enum OutputLine: Equatable, Sendable {
    case stdout(String)
    case stderr(String)

    /// The line's text, whichever stream it came from.
    public var text: String {
        switch self {
        case .stdout(let text), .stderr(let text): text
        }
    }
}

/// Per-call options for `Exec`. The defaults suit a quick read.
public struct ExecOptions: Sendable {
    /// Kill the process (SIGTERM, then SIGKILL) after this long. Nil waits forever.
    public var timeout: Duration?
    /// Bytes written to the process's stdin, which is then closed. With nil,
    /// stdin is `/dev/null`, so a tool that unexpectedly prompts gets EOF
    /// instead of hanging.
    public var input: Data?
    /// Shapes the environment (see `ExecutionContext.Purpose`).
    public var purpose: ExecutionContext.Purpose
    /// Throw `ExecError.failed` on a non-zero exit. Turn off for tools where a
    /// non-zero exit is an answer (`git diff --quiet`, `tofu plan -detailed-exitcode`).
    public var throwsOnFailure: Bool
    /// When set, stopping the process (cancel or timeout) sends SIGINT
    /// first and waits this long before SIGTERM, as Control-C would. tofu
    /// stops a plan cleanly on SIGINT and releases its state lock, which
    /// SIGTERM may not give it time to do.
    public var interruptGrace: Duration?
    /// Variables a particular tool needs, set after the context's (SwiftLint's
    /// `TOOLCHAIN_DIR` without Xcode). Never credentials: only their names
    /// may appear in the app (ADR 0004).
    public var environment: [String: String]

    public init(timeout: Duration? = .seconds(60), input: Data? = nil,
                purpose: ExecutionContext.Purpose = .command, throwsOnFailure: Bool = true,
                interruptGrace: Duration? = nil, environment: [String: String] = [:]) {
        self.timeout = timeout
        self.input = input
        self.purpose = purpose
        self.throwsOnFailure = throwsOnFailure
        self.interruptGrace = interruptGrace
        self.environment = environment
    }
}

/// Why a command did not produce a usable result. Every case carries what
/// the `CommandFailure` view shows: a one-line summary and the details
/// (usually stderr) behind a disclosure.
public enum ExecError: Error, Sendable {
    /// The tool is not on the search path (or its override does not exist).
    case toolNotFound(tool: String, searchPath: [String])
    /// The process could not be started at all.
    case launchFailed(command: [String], reason: String)
    /// It ran and exited non-zero (or died from a signal).
    case failed(ExecResult)
    /// It ran past its timeout and was killed.
    case timedOut(command: [String], after: Duration, stderr: String)
    /// The calling task was cancelled and the process was stopped.
    case cancelled

    /// One line for the failure's headline.
    public var summary: String {
        switch self {
        case .toolNotFound(let tool, _):
            "\(tool) was not found."
        case .launchFailed(let command, _):
            "\(ExecResult.displayCommand(command)) could not be started."
        case .failed(let result):
            result.exitedNormally
                ? "\(result.displayCommand) failed with exit code \(result.exitCode)."
                : "\(result.displayCommand) was stopped by signal \(result.exitCode)."
        case .timedOut(let command, let after, _):
            "\(ExecResult.displayCommand(command)) timed out after \(after.formatted(.units(allowed: [.seconds, .minutes])))."
        case .cancelled:
            "The command was cancelled."
        }
    }

    /// The longer explanation: stderr when the process wrote any.
    public var details: String {
        switch self {
        case .toolNotFound(_, let searchPath):
            "Searched:\n" + searchPath.joined(separator: "\n")
        case .launchFailed(_, let reason):
            reason
        case .failed(let result):
            result.stderr.isEmpty ? result.output : result.stderr
        case .timedOut(_, _, let stderr):
            stderr
        case .cancelled:
            ""
        }
    }
}

extension ExecError: LocalizedError {
    public var errorDescription: String? { summary }
}
