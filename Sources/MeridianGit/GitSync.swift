import Foundation

/// How the checked-out branch stands against its upstream, for the status
/// bar's "↑ 2 ↓ 0" item (VS Code's sync item): commits to push and to pull.
/// The app runs `git` through `Exec` (ADR 0004); this type only builds the
/// arguments and reads the output, so it stays testable without a
/// repository.
///
/// The counts compare against the remote-tracking branch as of the last
/// fetch: Meridian doesn't fetch in the background, so "↓ 0" can be stale
/// until a sync (which pulls, and so fetches) or a fetch in the terminal.
public enum GitSync: Equatable, Sendable {
    /// The branch tracks `upstream` (`origin/main`).
    case tracking(upstream: String, ahead: Int, behind: Int)
    /// The branch has no upstream yet: it can be published.
    case unpublished
    /// The upstream is set but no longer exists on the remote (deleted
    /// after a merge, say); publishing creates it again.
    case gone(upstream: String)

    /// `git for-each-ref` for one branch: its upstream's short name and the
    /// ahead/behind summary, tab-separated, in a single cheap call.
    public static func arguments(branch: String) -> [String] {
        ["for-each-ref", "--format=%(upstream:short)%09%(upstream:track)", "refs/heads/\(branch)"]
    }

    /// Reads the `arguments(branch:)` output: `origin/main\t[ahead 2, behind 1]`,
    /// `origin/main\t` when in step, `origin/x\t[gone]`, or an empty
    /// upstream. Nil for output it doesn't recognise (no such branch).
    public static func parse(_ output: String) -> GitSync? {
        guard let line = output.split(separator: "\n", omittingEmptySubsequences: true).first else { return nil }
        let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        let upstream = fields[0].trimmingCharacters(in: .whitespaces)
        guard !upstream.isEmpty else { return .unpublished }
        let track = fields.count > 1 ? fields[1].trimmingCharacters(in: .whitespaces) : ""
        if track == "[gone]" { return .gone(upstream: upstream) }
        var ahead = 0
        var behind = 0
        let inner = track.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        for part in inner.split(separator: ",") {
            let words = part.split(separator: " ")
            guard words.count == 2, let count = Int(words[1]) else { continue }
            switch words[0] {
            case "ahead": ahead = count
            case "behind": behind = count
            default: break
            }
        }
        return .tracking(upstream: upstream, ahead: ahead, behind: behind)
    }

    /// The command a click on the item runs, in a terminal tab so git can
    /// ask for credentials: pull (fast-forward only, as Phase 07 plans) and,
    /// with commits to send, push; or, for a branch without a live upstream,
    /// push it to `remote` and track it there.
    public func syncCommand(remote: String) -> [String] {
        switch self {
        case .tracking(_, let ahead, _):
            ahead > 0
                ? ["/bin/sh", "-c", "git pull --ff-only && git push"]
                : ["git", "pull", "--ff-only"]
        case .unpublished, .gone:
            ["git", "push", "--set-upstream", remote, "HEAD"]
        }
    }

    /// The remote to publish to: `origin` if there is one, else the first
    /// listed by `git remote`. Nil when the repository has no remote.
    public static func publishRemote(fromRemoteList output: String) -> String? {
        let remotes = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return remotes.contains("origin") ? "origin" : remotes.first
    }
}
