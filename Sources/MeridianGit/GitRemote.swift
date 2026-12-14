import Foundation

/// A command that talks to a remote: fetch, pull or push (Phase 07). They
/// run in the background through `Exec.stream`, with git's progress
/// streamed into the Git pane, and with `GIT_TERMINAL_PROMPT=0` so a
/// credential prompt fails at once instead of hanging a process nobody can
/// type into. When that happens, `isAuthenticationFailure` spots it and the
/// pane offers to run `interactiveArguments` in a terminal tab instead.
public enum GitRemoteCommand: Equatable, Hashable, Sendable {
    /// `git fetch --prune`: the remote's branches, without touching ours.
    case fetch
    /// `git pull`, fast-forward only unless the user chose rebase in Settings.
    case pull(rebase: Bool)
    /// `git push`; given a remote, the branch is published there and tracks it.
    case push(setUpstream: String?)

    /// The arguments for a background run: with `--progress`, since git only
    /// reports progress unasked when stderr is a terminal.
    public var arguments: [String] {
        switch self {
        case .fetch: ["fetch", "--prune", "--progress"]
        case .pull(let rebase): ["pull", rebase ? "--rebase" : "--ff-only", "--progress"]
        case .push(nil): ["push", "--progress"]
        case .push(let remote?): ["push", "--progress", "--set-upstream", remote, "HEAD"]
        }
    }

    /// The same command for a terminal tab, where git shows its own progress
    /// and may ask for credentials.
    public var interactiveArguments: [String] {
        ["git"] + arguments.filter { $0 != "--progress" }
    }

    /// "Fetching", "Pulling", "Pushing": the Git pane's progress line.
    public var progressTitle: String {
        switch self {
        case .fetch: "Fetching"
        case .pull: "Pulling"
        case .push(nil): "Pushing"
        case .push: "Publishing"
        }
    }

    /// "Fetch", "Pull", "Push": notifications and failure headlines.
    public var title: String {
        switch self {
        case .fetch: "Fetch"
        case .pull: "Pull"
        case .push(nil): "Push"
        case .push: "Publish"
        }
    }

    /// The commands a sync runs, in order (VS Code's sync item): pull, then
    /// push when there are commits to send; or, for a branch without a live
    /// upstream, publish it to `remote`.
    public static func sync(_ sync: GitSync, remote: String, rebase: Bool) -> [GitRemoteCommand] {
        switch sync {
        case .tracking(_, let ahead, _):
            ahead > 0 ? [.pull(rebase: rebase), .push(setUpstream: nil)] : [.pull(rebase: rebase)]
        case .unpublished, .gone:
            [.push(setUpstream: remote)]
        }
    }

    // MARK: Failures

    /// Phrases git, ssh and credential helpers print when they needed a
    /// password, token or key they couldn't ask for.
    static let authenticationPhrases = [
        "terminal prompts disabled",
        "could not read username",
        "could not read password",
        "authentication failed",
        "permission denied (publickey",
        "host key verification failed",
        "invalid username or password",
        "http basic: access denied",
        "the requested url returned error: 401",
        "the requested url returned error: 403",
    ]

    /// Whether `stderr` says the command failed for want of credentials, so
    /// it may work in a terminal where git can ask.
    public static func isAuthenticationFailure(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        return authenticationPhrases.contains { text.contains($0) }
    }
}

/// One line of git's progress output (`Receiving objects:  45% (450/1000)`),
/// read so the Git pane can show a bar rather than raw text.
public struct GitProgress: Equatable, Sendable {
    /// What git is doing: "Receiving objects", "Writing objects".
    public var phase: String
    /// 0...1, when the line has a percentage.
    public var fraction: Double?

    public init(phase: String, fraction: Double? = nil) {
        self.phase = phase
        self.fraction = fraction
    }

    /// Reads a progress line, with or without git's `remote: ` prefix. Nil
    /// for lines that aren't progress (`To github.com:…`, `* branch main`).
    public static func parse(_ line: String) -> GitProgress? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("remote:") { text = text.dropFirst(7).trimmingCharacters(in: .whitespaces) }
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let phase = String(text[..<colon])
        let rest = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        // Phases are words ("Resolving deltas"), never paths or URLs.
        guard !phase.isEmpty, phase.allSatisfy({ $0.isLetter || $0 == " " }) else { return nil }
        guard let percent = rest.firstIndex(of: "%") else {
            // "Enumerating objects: 12, done." has a count but no percentage.
            return rest.first?.isNumber == true ? GitProgress(phase: phase) : nil
        }
        guard let value = Double(rest[..<percent].trimmingCharacters(in: .whitespaces)) else { return nil }
        return GitProgress(phase: phase, fraction: min(max(value / 100, 0), 1))
    }
}
