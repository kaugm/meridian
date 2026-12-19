import Foundation
import MeridianCore

/// Runs linters through `Exec` (ADR 0004, ADR 0031). Like `GitService` and
/// `TofuService`, it is a thin actor over `Exec.run`: finding the linter,
/// feeding it the text and reading its report.
public actor LintService {
    private let exec: Exec
    private let inherited: [String: String]
    /// `xcode-select -p`, read once (SwiftLint needs it); nil until then.
    private var developerDirectory: String??

    public init(exec: Exec = .shared, inherited: [String: String] = ProcessInfo.processInfo.environment) {
        self.exec = exec
        self.inherited = inherited
    }

    /// The active developer directory, or nil when `xcode-select` can't say.
    private func activeDeveloperDirectory() async -> String? {
        if let known = developerDirectory { return known }
        let result = try? await exec.run("xcode-select", ["-p"], options: ExecOptions(timeout: .seconds(10)))
        let path = result.map { $0.output.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        developerDirectory = .some(path)
        return path
    }

    /// The executable to run for `linter` in the project at `root`, or nil
    /// when it isn't installed. A project-local install wins over the
    /// search path (and a Settings › Tools override), as it does in other
    /// editors: it is the version the project pins, with its plugins.
    public func executable(for linter: Linter, root: URL) async -> String? {
        let manager = FileManager.default
        for relative in linter.localPaths {
            let path = root.appending(path: relative).path
            if manager.isExecutableFile(atPath: path) { return path }
        }
        return await exec.locate(linter.tool.name)
    }

    /// Lints `text`, the contents of `file`, and returns its problems.
    ///
    /// A `.savedFile` linter reads `file` from disk, so `text` must be what
    /// is saved there, or positions won't match. Cancelling the calling
    /// task stops the linter.
    public func lint(
        _ linter: Linter, executable: String, text: String, file: URL, root: URL,
        context: ExecutionContext
    ) async throws(LintError) -> [Diagnostic] {
        let developer = linter.tool == .swiftlint ? await activeDeveloperDirectory() : nil
        let options = ExecOptions(
            timeout: .seconds(30),
            input: linter.input == .stdin ? Data(text.utf8) : nil,
            throwsOnFailure: false,
            environment: linter.environment(developerDirectory: developer, inherited: inherited)
        )
        let result: ExecResult
        do {
            result = try await exec.run(executable, linter.arguments(for: file, text: text),
                                        in: linter.workingDirectory(for: file, root: root),
                                        context: context, options: options)
        } catch .cancelled {
            throw .cancelled
        } catch {
            throw .failed(tool: linter.tool.name, detail: error.summary)
        }
        if Task.isCancelled { throw .cancelled }
        guard result.exitedNormally else {
            throw .failed(tool: linter.tool.name, detail: "stopped: " + LintError.summary(stderr: result.stderr, stdout: result.stdout))
        }
        return try linter.diagnostics(stdout: result.stdout, stderr: result.stderr, text: text, file: file)
    }
}
