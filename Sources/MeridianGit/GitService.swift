import Foundation
import MeridianCore

/// Where a repository is, as `git rev-parse` reports it for a folder.
public struct GitRepository: Equatable, Sendable {
    /// The work tree's top level, where every git command runs.
    public var topLevel: URL
    /// The git folder (`.git`, or a worktree's own).
    public var gitDirectory: URL
    /// The project folder relative to the top level ("" at the top, else
    /// `infra/` with a trailing slash), for mapping status paths to the
    /// Files tree.
    public var prefix: String

    public init(topLevel: URL, gitDirectory: URL, prefix: String) {
        self.topLevel = topLevel
        self.gitDirectory = gitDirectory
        self.prefix = prefix
    }

    /// Reads `git rev-parse --show-toplevel --git-dir --show-prefix`, run in
    /// `folder` (the git folder may be relative to it). Nil if git didn't
    /// answer with a top level.
    public static func parse(_ output: String, folder: URL) -> GitRepository? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2, !lines[0].isEmpty, !lines[1].isEmpty else { return nil }
        let gitDir = lines[1].hasPrefix("/") ? URL(fileURLWithPath: lines[1])
                                             : folder.appendingPathComponent(lines[1])
        return GitRepository(topLevel: URL(fileURLWithPath: lines[0]),
                             gitDirectory: gitDir.standardizedFileURL,
                             prefix: lines.count > 2 ? lines[2] : "")
    }
}

/// Runs git for one repository (ARCHITECTURE §1: stores call actor
/// services, which run CLI tools through `Exec`). Every call goes through
/// `Exec` with the window's `ExecutionContext` (ADR 0004); reads that run
/// on their own use `GIT_OPTIONAL_LOCKS=0` so they never fight the user's
/// own git in a terminal for `index.lock`. Errors come back as `ExecError`
/// for `CommandFailureView`.
///
/// Commands that talk to a remote (fetch, pull, push) are not here: they
/// may ask for credentials, so the app runs them in a terminal tab.
public actor GitService {
    public let repository: GitRepository
    private let exec: Exec

    public init(repository: GitRepository, exec: Exec = .shared) {
        self.repository = repository
        self.exec = exec
    }

    /// Finds the repository holding `folder`. Nil outside one, or if git
    /// is missing.
    public static func detect(in folder: URL, context: ExecutionContext, exec: Exec = .shared) async -> GitRepository? {
        let options = ExecOptions(timeout: .seconds(10), purpose: .gitBackgroundRead, throwsOnFailure: false)
        guard let result = try? await exec.run("git", ["rev-parse", "--show-toplevel", "--git-dir", "--show-prefix"],
                                               in: folder, context: context, options: options),
              result.succeeded else { return nil }
        return GitRepository.parse(result.output, folder: folder)
    }

    /// Makes `folder` a repository (`git init`), after the user confirmed.
    public static func initialize(_ folder: URL, context: ExecutionContext, exec: Exec = .shared) async throws(ExecError) {
        _ = try await exec.run("git", ["init"], in: folder, context: context, options: ExecOptions(timeout: .seconds(30)))
    }

    // MARK: Running

    /// Runs `git` at the top level. `background` marks reads the user
    /// didn't ask for (status refreshes, gutter markers).
    @discardableResult
    public func run(_ arguments: [String], context: ExecutionContext, input: Data? = nil,
                    background: Bool = false, timeout: Duration = .seconds(60),
                    acceptExitCodes: Set<Int32> = [0]) async throws(ExecError) -> ExecResult {
        let options = ExecOptions(timeout: timeout, input: input,
                                  purpose: background ? .gitBackgroundRead : .command, throwsOnFailure: false)
        let result = try await exec.run("git", arguments, in: repository.topLevel, context: context, options: options)
        guard result.exitedNormally, acceptExitCodes.contains(result.exitCode) else { throw .failed(result) }
        return result
    }

    // MARK: Status

    /// The work tree's status. Parsing runs here, off the main actor.
    public func status(context: ExecutionContext) async throws(ExecError) -> GitStatus {
        let result = try await run(GitStatus.arguments, context: context, background: true, timeout: .seconds(60))
        return GitStatus.parse(result.output)
    }

    /// The branches, newest first.
    public func branches(context: ExecutionContext) async throws(ExecError) -> [GitBranch] {
        let result = try await run(GitBranch.listArguments, context: context, background: true, timeout: .seconds(20))
        return GitBranch.parseList(result.output)
    }

    /// The remotes' names (`origin`), for publishing a branch.
    public func remotes(context: ExecutionContext) async throws(ExecError) -> [String] {
        let result = try await run(["remote"], context: context, background: true, timeout: .seconds(10))
        return result.output.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// The tip commit's hash, subject and date, for the branch popup. Nil
    /// before the first commit.
    public func lastCommit(context: ExecutionContext) async -> (hash: String, subject: String, date: Date)? {
        guard let result = try? await run(["log", "-1", "--format=%h%x1f%ct%x1f%s"], context: context, background: true),
              case let fields = result.output.trimmingCharacters(in: .newlines).split(separator: "\u{1F}", maxSplits: 2,
                                                                                       omittingEmptySubsequences: false),
              fields.count == 3 else { return nil }
        return (String(fields[0]), String(fields[2]), Date(timeIntervalSince1970: TimeInterval(fields[1]) ?? 0))
    }

    // MARK: Staging

    /// Stages `paths` (from the top level), deletions included.
    public func stage(_ paths: [String], context: ExecutionContext) async throws(ExecError) {
        guard !paths.isEmpty else { return }
        try await run(["add", "-A", "--"] + paths, context: context)
    }

    /// Stages everything, new files included.
    public func stageAll(context: ExecutionContext) async throws(ExecError) {
        try await run(["add", "-A"], context: context)
    }

    /// Takes `paths` out of the index, keeping the work tree. Before the
    /// first commit there is no `HEAD` to restore from, so the files are
    /// removed from the index instead (they become untracked again).
    public func unstage(_ paths: [String], unborn: Bool, context: ExecutionContext) async throws(ExecError) {
        guard !paths.isEmpty else { return }
        if unborn {
            try await run(["rm", "--cached", "-r", "-q", "--"] + paths, context: context)
        } else {
            try await run(["restore", "--staged", "--"] + paths, context: context)
        }
    }

    public func unstageAll(unborn: Bool, context: ExecutionContext) async throws(ExecError) {
        if unborn {
            try await run(["rm", "--cached", "-r", "-q", "--", "."], context: context)
        } else {
            try await run(["restore", "--staged", "--", "."], context: context)
        }
    }

    /// Throws away the work tree's changes to tracked `paths`, back to the
    /// index. Untracked files are not touched here: the app moves those to
    /// the Trash so they can be recovered.
    public func discard(_ paths: [String], context: ExecutionContext) async throws(ExecError) {
        guard !paths.isEmpty else { return }
        try await run(["restore", "--worktree", "--"] + paths, context: context)
    }

    // MARK: Committing

    /// Commits the index with `message`, passed on standard input so any
    /// text is safe. Hooks run; a hook that fails makes this throw with its
    /// output in the error's details.
    public func commit(message: String, amend: Bool, context: ExecutionContext) async throws(ExecError) {
        var arguments = ["commit", "--file=-", "--cleanup=strip"]
        if amend { arguments.append("--amend") }
        try await run(arguments, context: context, input: Data(message.utf8), timeout: .seconds(300))
    }

    /// The last commit's full message, for Amend.
    public func lastCommitMessage(context: ExecutionContext) async throws(ExecError) -> String {
        try await run(["log", "-1", "--format=%B"], context: context).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Diffs

    /// The diff of `path` (from the top level) in `mode`. An untracked file
    /// diffs against nothing, so it shows as all added.
    public func diff(_ path: String, mode: GitDiff.Mode, untracked: Bool, unborn: Bool,
                     context: ExecutionContext) async throws(ExecError) -> GitDiff {
        let output: String
        if untracked {
            output = try await run(GitDiff.noIndexArguments(old: "/dev/null", new: path), context: context,
                                   background: true, acceptExitCodes: [0, 1]).output
        } else if unborn && mode != .unstaged {
            // No HEAD yet: the staged side is everything in the index.
            output = try await run(GitDiff.arguments(mode: .staged, paths: [path]), context: context, background: true).output
        } else {
            output = try await run(GitDiff.arguments(mode: mode, paths: [path]), context: context, background: true).output
        }
        return GitDiff.parse(output)
    }

    /// Lines changed since `HEAD` in `path`, for the editor's gutter. Empty
    /// for files git doesn't track.
    public func lineChanges(_ path: String, context: ExecutionContext) async -> [(line: Int, kind: GitLineChanges.Kind)] {
        guard let result = try? await run(GitDiff.arguments(mode: .head, paths: [path], contextLines: 0),
                                          context: context, background: true, timeout: .seconds(20)),
              let file = GitDiff.parse(result.output).files.first
        else { return [] }
        return GitLineChanges.markers(for: file)
    }

    /// Diffs two files on disk, outside the index: the editor's Compare
    /// (an unsaved buffer against the file that changed under it).
    public func diffFiles(old: URL, new: URL, context: ExecutionContext) async throws(ExecError) -> GitDiff {
        let output = try await run(GitDiff.noIndexArguments(old: old.path, new: new.path), context: context,
                                   background: true, acceptExitCodes: [0, 1]).output
        return GitDiff.parse(output)
    }

    // MARK: Branches

    /// Checks out `branch`. A remote branch gets a local branch that tracks
    /// it. git refuses if local changes would be overwritten, and says so.
    public func switchTo(_ branch: GitBranch, context: ExecutionContext) async throws(ExecError) {
        if branch.isRemote {
            try await run(["switch", "--track", branch.name], context: context)
        } else {
            try await run(["switch", branch.name], context: context)
        }
    }

    /// Creates `name` at `HEAD` and switches to it, keeping local changes.
    public func createBranch(_ name: String, context: ExecutionContext) async throws(ExecError) {
        try await run(["switch", "-c", name], context: context)
    }
}
