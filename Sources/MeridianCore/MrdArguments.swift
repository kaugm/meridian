/// What `mrd` was asked to do, parsed from its command line.
///
/// Lives in MeridianCore rather than the `mrd` target so it can be unit
/// tested; `mrd` itself only performs the result. There is deliberately no
/// argument-parser dependency: the whole grammar is
/// `mrd [path] [--new-window] | --version | --help`.
public enum MrdArguments: Equatable, Sendable {
    /// Open `path` (default `.`), in another window if `newWindow`.
    case open(path: String, newWindow: Bool)
    case version
    case help
    /// The arguments were invalid; the message is printed to stderr.
    case invalid(String)

    /// The usage text printed by `--help` and after an invalid invocation.
    public static let usage = """
        usage: mrd [path] [--new-window]
               mrd --version

        Opens a folder in Meridian. With no path, opens the current directory.
        If the folder is already open, its window comes to the front.

          -n, --new-window   open another window even if the folder is open
          -v, --version      print the version
          -h, --help         print this help
        """

    /// Parses the arguments after the program name.
    public static func parse(_ arguments: [String]) -> MrdArguments {
        var path: String?
        var newWindow = false
        var onlyPaths = false
        for argument in arguments {
            if !onlyPaths && argument.hasPrefix("-") && argument != "-" {
                switch argument {
                case "--": onlyPaths = true
                case "-n", "--new-window": newWindow = true
                case "-v", "--version": return .version
                case "-h", "--help": return .help
                default: return .invalid("unknown option: \(argument)")
                }
            } else if path == nil {
                path = argument
            } else {
                return .invalid("only one path can be opened at a time")
            }
        }
        return .open(path: path ?? ".", newWindow: newWindow)
    }
}
