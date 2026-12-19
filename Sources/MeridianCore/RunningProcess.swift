import Foundation

/// One launched subprocess, with its output delivered as chunks and a single
/// completion once it has exited *and* both pipes have reached end of file.
///
/// Waiting for all three avoids the classic `Process` race where the
/// termination handler fires before the last output has been read. Output
/// arrives through `readabilityHandler`, so no thread blocks per process.
///
/// Used only by `Exec`, which wraps it in async APIs. The mutable state is
/// guarded by `lock`, hence `@unchecked Sendable`.
final class RunningProcess: @unchecked Sendable {
    /// Which pipe a chunk came from.
    enum Stream: Sendable { case stdout, stderr }

    /// Why the process was asked to stop, if it was.
    enum StopCause: Sendable { case cancelled, timedOut }

    /// How the process ended.
    struct Exit: Sendable {
        let status: Int32
        let exitedNormally: Bool
        let stopCause: StopCause?
    }

    /// How long SIGTERM gets before SIGKILL.
    static let killGrace: Duration = .seconds(2)

    private let process = Process()
    private let stdoutPipe = Pipe.closingOnExec()
    private let stderrPipe = Pipe.closingOnExec()
    private let input: Data?
    private let lock = NSLock()

    private var openPipes = 2
    private var terminated = false
    private var stopCause: StopCause?
    private var onOutput: (@Sendable (Stream, Data) -> Void)?
    private var onExit: (@Sendable (Exit) -> Void)?

    init(executable: String, arguments: [String], directory: URL?, environment: [String: String], input: Data?) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        if let directory { process.currentDirectoryURL = directory }
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        self.input = input
    }

    // MARK: Running

    /// Launches the process. `onOutput` gets each chunk as it is read;
    /// `onExit` is called exactly once, after the last chunk. If `stop` was
    /// called first, nothing is launched and `onExit` reports the stop.
    func start(
        onOutput: @escaping @Sendable (Stream, Data) -> Void,
        onExit: @escaping @Sendable (Exit) -> Void
    ) throws {
        lock.lock()
        if let cause = stopCause {
            lock.unlock()
            onExit(Exit(status: SIGTERM, exitedNormally: false, stopCause: cause))
            return
        }
        self.onOutput = onOutput
        self.onExit = onExit
        lock.unlock()

        let stdinPipe: Pipe? = input == nil ? nil : Pipe.closingOnExec()
        process.standardInput = stdinPipe ?? FileHandle.nullDevice

        watch(stdoutPipe, as: .stdout)
        watch(stderrPipe, as: .stderr)
        process.terminationHandler = { [weak self] _ in
            self?.lock.withLock { self?.terminated = true }
            self?.finishIfDone()
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            lock.withLock { self.onOutput = nil; self.onExit = nil }
            throw error
        }

        if let stdinPipe, let input {
            // Write off the caller's thread: a large input can fill the pipe
            // buffer until the child reads it.
            let handle = stdinPipe.fileHandleForWriting
            // A child may exit before reading it all (`bash -n` stops at the
            // first syntax error). The write must then fail, not raise the
            // SIGPIPE that would end the app.
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global(qos: .userInitiated).async {
                try? handle.write(contentsOf: input)
                try? handle.close()
            }
        }
    }

    /// Asks the process to stop: SIGTERM now, SIGKILL if it is still running
    /// after `killGrace`. With `interruptGrace`, SIGINT comes first and
    /// SIGTERM only once that much time has passed. Safe to call more than
    /// once, before `start`, or after the process exited.
    func stop(_ cause: StopCause, interruptGrace: Duration? = nil) {
        let shouldSignal = lock.withLock { () -> Bool in
            // A process that already exited finished on its own terms.
            guard stopCause == nil, !terminated else { return false }
            stopCause = cause
            return true
        }
        guard shouldSignal, process.isRunning else { return }
        let pid = process.processIdentifier
        guard let interruptGrace else {
            terminate(pid)
            return
        }
        process.interrupt()
        Task.detached { [weak self] in
            try? await Task.sleep(for: interruptGrace)
            guard let self, self.process.isRunning, self.process.processIdentifier == pid else { return }
            self.terminate(pid)
        }
    }

    /// SIGTERM, then SIGKILL after `killGrace`.
    private func terminate(_ pid: Int32) {
        process.terminate()
        Task.detached { [weak self] in
            try? await Task.sleep(for: RunningProcess.killGrace)
            guard let self, self.process.isRunning, self.process.processIdentifier == pid else { return }
            kill(pid, SIGKILL)
        }
    }

    // MARK: Plumbing

    private func watch(_ pipe: Pipe, as stream: Stream) {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty {
                handle.readabilityHandler = nil
                self.lock.withLock { self.openPipes -= 1 }
                self.finishIfDone()
            } else {
                let callback = self.lock.withLock { self.onOutput }
                callback?(stream, data)
            }
        }
    }

    /// Calls `onExit` once the process has exited and both pipes are drained.
    private func finishIfDone() {
        let callback: (@Sendable (Exit) -> Void)? = lock.withLock {
            guard terminated, openPipes == 0, let onExit else { return nil }
            self.onExit = nil
            self.onOutput = nil
            return onExit
        }
        guard let callback else { return }
        callback(Exit(
            status: process.terminationStatus,
            exitedNormally: process.terminationReason == .exit,
            stopCause: lock.withLock { stopCause }
        ))
    }
}

// MARK: - Close-on-exec pipes

extension Pipe {
    /// A pipe whose two descriptors are closed in any program another
    /// thread `exec`s while the pipe is open.
    ///
    /// The terminal forks shells with `forkpty`, which copies every open
    /// descriptor. A shell forked between creating a plain `Pipe` and
    /// `Process` launching its program keeps a copy of the write end, so the
    /// read end never reaches end of file and the command never finishes
    /// (the file tree's first git call hung whenever a terminal started at
    /// launch). `Process` still hands the pipe to its own child: installing
    /// it as stdout or stderr there clears the flag on that copy. The gap
    /// between `pipe()` and `fcntl` remains, but it is a few instructions
    /// rather than a whole `await`.
    static func closingOnExec() -> Pipe {
        let pipe = Pipe()
        for handle in [pipe.fileHandleForReading, pipe.fileHandleForWriting] {
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFD)
            if flags >= 0 { _ = fcntl(fd, F_SETFD, flags | FD_CLOEXEC) }
        }
        return pipe
    }
}
