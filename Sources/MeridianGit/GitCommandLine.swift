import MeridianCore

/// A git command typed into the Power Menu's `#` mode (ADR 0032),
/// read into what Meridian does with it.
///
/// The everyday commands go to the Source Control pane's own operations,
/// so they refresh the pane and stream their progress as its buttons do:
/// `add .` stages everything, `commit -m …` commits what is staged, and a
/// bare `fetch`, `pull` or `push` runs like the pane's. Anything else, or
/// those commands with other options (`push origin main`), runs as typed
/// in a terminal tab, where git can show its output and ask for
/// credentials.
public enum GitCommandLine: Equatable, Sendable {
    /// `add .`, `add -A`, `add --all`.
    case stageAll
    /// `commit -m message`, of what is staged. The message may be quoted
    /// or not: `commit -m fix the vpc` works. (`commit -am …` runs in a
    /// terminal, with its unquoted words joined into one message too.)
    case commit(message: String)
    case fetch
    case pull
    case push
    /// Any other command: git's arguments, without `git`.
    case run([String])

    /// git's everyday subcommands, as one string like tofu's: a line that
    /// starts with one is more likely a command than a commit to find.
    private static let subcommands = Set("""
        add am apply archive bisect blame branch bundle checkout cherry-pick clean clone commit config describe \
        diff fetch format-patch fsck gc grep help init log ls-files ls-remote merge mv notes pull push range-diff \
        rebase reflog remote reset restore revert rev-parse rm shortlog show sparse-checkout stash status submodule \
        switch tag version worktree
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Whether `text` starts with `git`, an option or a known subcommand.
    /// Other text (`fix the vpc`, a hash) is a commit search first, though
    /// it can still be run: it may be one of the user's aliases.
    public static func isCommand(_ text: String) -> Bool {
        guard let first = ShellWords.split(text).first else { return false }
        return first == "git" || first.hasPrefix("-") || subcommands.contains(first)
    }

    /// Reads `text`, with or without a leading `git`; nil when empty.
    public init?(_ text: String) {
        var words = ShellWords.split(text)
        if words.first == "git" { words.removeFirst() }
        guard let command = words.first else { return nil }
        let rest = Array(words.dropFirst())
        switch (command, rest) {
        case ("add", ["."]), ("add", ["-A"]), ("add", ["--all"]):
            self = .stageAll
        case ("commit", _) where rest.count >= 2 && ["-m", "--message", "-am"].contains(rest[0]):
            let message = rest.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if message.isEmpty {
                self = .run(words)
            } else if rest[0] == "-am" {
                self = .run(["commit", "-am", message])
            } else {
                self = .commit(message: message)
            }
        case ("fetch", []): self = .fetch
        case ("pull", []): self = .pull
        case ("push", []): self = .push
        default: self = .run(words)
        }
    }
}
