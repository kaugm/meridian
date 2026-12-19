import MeridianCore

/// What the Power Menu's `%` mode (ADR 0032) does with its text: a
/// tofu command, or a search of the OpenTofu state.
///
/// Text that starts with a tofu subcommand (or a global option such as
/// `-chdir=…`) is a command; anything else (`aws_vpc.main`, `aws_vpc`,
/// `cidr_block=10.0.0.0/16`) searches the state (ADR 0028). Resource addresses and types never collide with
/// subcommand names. The commands Meridian has a view for, typed bare,
/// open that view: `plan` the Plan popup, `validate` the Problems, `fmt`
/// the pane, where it reports, `init` its confirmation. Everything else runs
/// as typed in a terminal tab in the root's folder, with the window's
/// context. `CommandGuard` still refuses the changing commands there.
public enum TofuCommandLine: Equatable, Sendable {
    case plan
    case validate
    case format
    case initialize
    /// tofu's arguments, without `tofu`, to run in a terminal.
    case run([String])
    /// Text to find in the state (`TofuStateQuery`).
    case searchState(String)

    /// What to find in the state while this is typed: a search's text, or
    /// for `output` and `output name` the outputs of that name, which are
    /// worth seeing without running anything. Nil for other commands.
    public var stateQuery: String? {
        switch self {
        case .searchState(let query): query
        case .run(["output"]): TofuStateOutput.addressPrefix
        case .run(let words) where words.count == 2 && words[0] == "output" && !words[1].hasPrefix("-"):
            TofuStateOutput.addressPrefix + words[1]
        default: nil
        }
    }

    /// tofu's subcommands (`tofu -help`), plus Terraform's few extras, so
    /// they are read as commands rather than state searches. One string,
    /// so the source scan for apply arguments (ADR 0029) has nothing to
    /// flag: knowing the name is how `% apply` gets refused, not run.
    public static let subcommands = Set("""
        init validate plan apply destroy console fmt force-unlock get graph import login logout metadata \
        output providers refresh show state taint test untaint version workspace help modules
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Reads `text`, with or without a leading `tofu` (or `terraform`);
    /// nil when empty.
    public init?(_ text: String) {
        var words = ShellWords.split(text)
        if let first = words.first, first == "tofu" || first == "terraform" { words.removeFirst() }
        guard let first = words.first else { return nil }
        guard Self.subcommands.contains(first) || first.hasPrefix("-") else {
            self = .searchState(text.trimmingCharacters(in: .whitespaces))
            return
        }
        switch words {
        case ["plan"]: self = .plan
        case ["validate"]: self = .validate
        case ["fmt"]: self = .format
        case ["init"]: self = .initialize
        default: self = .run(words)
        }
    }
}
