import MeridianCore

/// A git command typed into the command palette's `#` mode (ADR 0032),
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
