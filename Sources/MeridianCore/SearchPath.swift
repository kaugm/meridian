import Foundation
import os

/// The directories `Exec` searches for tools such as git, tofu and aws.
///
/// An app launched from Finder or the Dock gets launchd's minimal `PATH`
/// (`/usr/bin:/bin:/usr/sbin:/sbin`), which misses Homebrew, mise, asdf and
/// everything else a shell profile adds. So Meridian asks the user's login
/// shell for its `PATH` once (as vtx's `CommandMenu` does) and merges in the
/// `PATH` that `mrd` passed from the shell that ran it.
public enum SearchPath {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "exec")

    /// Always-searched fallbacks, so a missing or broken shell profile still
    /// finds Homebrew and system tools.
    public static let fallback = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    // MARK: Merging

    /// Joins `PATH` strings in priority order, dropping empty entries and
    /// later duplicates, then appends `fallback` entries not yet present.
    ///
    /// Order: the login shell first (the user's configured environment),
    /// then `mrd`'s caller (which may add a project-local directory, for
    /// example from direnv), then the fallbacks.
    public static func merge(_ paths: [String?], fallback: [String] = SearchPath.fallback) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let entries = paths.compactMap { $0 }.flatMap { $0.split(separator: ":").map(String.init) } + fallback
        for entry in entries {
            var dir = entry.trimmingCharacters(in: .whitespaces)
            while dir.count > 1 && dir.hasSuffix("/") { dir.removeLast() }
            guard !dir.isEmpty, dir.hasPrefix("/"), seen.insert(dir).inserted else { continue }
            result.append(dir)
        }
        return result
    }

    /// Finds `tool` in `directories` (first executable match wins). A name
    /// containing `/` is taken as a path and only checked for being executable.
    public static func resolve(_ tool: String, in directories: [String]) -> String? {
        let manager = FileManager.default
        if tool.contains("/") {
            let path = (tool as NSString).expandingTildeInPath
            return isExecutableFile(path, manager) ? path : nil
        }
        for dir in directories {
            let candidate = dir + "/" + tool
            if isExecutableFile(candidate, manager) { return candidate }
        }
        return nil
    }

    private static func isExecutableFile(_ path: String, _ manager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return manager.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
            && manager.isExecutableFile(atPath: path)
    }

    // MARK: Login shell

    /// The user's login shell: `$SHELL`, or zsh when it is unset (the macOS
    /// default).
    public static func loginShell(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let shell = environment["SHELL"], !shell.isEmpty { return shell }
        return "/bin/zsh"
    }

    /// Runs `$SHELL -l -c 'printf %s "$PATH"'` and returns the result, or nil
    /// if the shell fails or takes longer than `timeout` (a slow profile must
    /// not stall tool lookup forever; the fallbacks still apply).
    ///
    /// Login, not interactive (`-i`): an interactive shell may print a
    /// banner, start a prompt theme, or wait on the tty.
    public static func captureLoginShellPATH(
        shell: String = loginShell(),
        timeout: Duration = .seconds(5)
    ) async -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-c", "printf %s \"$PATH\""]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe.closingOnExec()
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            log.error("login shell \(shell, privacy: .public) failed to start: \(error.localizedDescription, privacy: .public)")
            return nil
        }

        let timer = Task {
            try await Task.sleep(for: timeout)
            if process.isRunning {
                log.error("login shell PATH capture timed out")
                process.terminate()
            }
        }
        // Blocking read off the cooperative pool: the shell writes little and exits.
        let data: Data = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: data)
            }
        }
        timer.cancel()

        guard process.terminationReason == .exit, process.terminationStatus == 0,
              let path = String(data: data, encoding: .utf8), !path.isEmpty
        else { return nil }
        // A profile may print to stdout before our printf; PATH is the last line.
        return path.split(separator: "\n").last.map(String.init)
    }
}
