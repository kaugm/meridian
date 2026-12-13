import Foundation

/// The per-window scope every subprocess runs in: which AWS profile and tofu
/// workspace apply, and how the tool search path is set (ADR 0004).
///
/// Meridian never changes the user's shells or `~/.aws`. Instead each window
/// has one context, and `Exec` and new terminal sessions (`ShellLaunch`)
/// build the child's environment from it. That makes the profile and
/// workspace a property of the processes Meridian starts, nothing more.
/// Terminal tabs (`ShellLaunch`) get the profile but not the viewed
/// workspace, which applies to Meridian's own commands only.
public struct ExecutionContext: Equatable, Sendable {
    /// Environment variables holding AWS credentials. They take precedence
    /// over `AWS_PROFILE`, so they are removed whenever a profile is chosen;
    /// otherwise the window would silently act as whoever exported them.
    public static let credentialVariables: Set<String> = [
        "AWS_ACCESS_KEY_ID",
        "AWS_SECRET_ACCESS_KEY",
        "AWS_SESSION_TOKEN",
    ]

    /// The AWS profile for this window, or nil to leave the environment's own.
    public var awsProfile: String?
    /// The tofu workspace being *viewed*, set as `TF_WORKSPACE` for
    /// Meridian's own commands only. Nil leaves tofu on the folder's selected
    /// workspace.
    public var tofuWorkspace: String?

    public init(awsProfile: String? = nil, tofuWorkspace: String? = nil) {
        self.awsProfile = awsProfile.flatMap { $0.isEmpty ? nil : $0 }
        self.tofuWorkspace = tofuWorkspace.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What a command is for, where that changes its environment.
    public enum Purpose: Sendable {
        /// Any command, run on the user's behalf.
        case command
        /// A git read in the background (status, log for badges). Sets
        /// `GIT_OPTIONAL_LOCKS=0` so it never takes `index.lock` and so never
        /// collides with the user's own git commands in a terminal.
        case gitBackgroundRead
        /// A process in a terminal tab, which a person types into: git may
        /// prompt for credentials there.
        case interactive
    }

    // MARK: Environment

    /// Builds a child's environment from `base` (normally the app's own):
    /// sets `PATH` to `searchPath`, applies the profile and workspace, and
    /// (except for `.interactive`) turns off git's prompts, which would hang
    /// a process nobody can type into.
    ///
    /// Only variable *names* matter to the decisions made here; values pass
    /// through untouched and are never logged (ADR 0004).
    public func environment(
        base: [String: String],
        searchPath: String,
        purpose: Purpose = .command
    ) -> [String: String] {
        var env = base
        env["PATH"] = searchPath

        if let awsProfile {
            env["AWS_PROFILE"] = awsProfile
            for name in Self.credentialVariables { env.removeValue(forKey: name) }
        }
        if let tofuWorkspace {
            env["TF_WORKSPACE"] = tofuWorkspace
        }

        if purpose != .interactive {
            env["GIT_TERMINAL_PROMPT"] = "0"
        }
        if purpose == .gitBackgroundRead {
            env["GIT_OPTIONAL_LOCKS"] = "0"
        }
        return env
    }

    /// Names of the credential variables present in `environment`, for the
    /// warning shown when Meridian (or the shell that ran `mrd`) has them set.
    public static func credentialVariableNames(in names: some Sequence<String>) -> [String] {
        names.filter(credentialVariables.contains).sorted()
    }
}
