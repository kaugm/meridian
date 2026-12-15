import Foundation

/// What the command palette does with its text (ADR 0032), picked by the
/// text's first character.
///
/// The palette is the title bar's search field: with no prefix it searches
/// the text in the project's files, as the field always did, so Command-F
/// keeps working; a prefix turns it into one of the other modes. Keeping
/// the modes in one field, chosen by typing, avoids a row of scope buttons
/// in a title bar that has room for one control (the UI stays flat).
public enum PaletteMode: String, CaseIterable, Sendable {
    /// No prefix: text in the files, listed in the Explorer.
    case text
    /// `>`: the app's actions (New Folder, Push, Plan…).
    case commands
    /// `#`: a git command line (`add .`, `commit -m …`, `push`).
    case git
    /// `/`: file names, or paths when the query has a `/`.
    case files
    /// `:`: a line (and column) in the selected editor tab.
    case line
    /// `$`: a shell command typed into the terminal.
    case terminal
    /// `~`: settings.
    case settings
    /// `%`: a tofu command line, or a search of the OpenTofu state.
    case tofu

    /// The character that selects the mode; nil for text, the default.
    public var prefix: Character? {
        switch self {
        case .text: nil
        case .commands: ">"
        case .git: "#"
        case .files: "/"
        case .line: ":"
        case .terminal: "$"
        case .settings: "~"
        case .tofu: "%"
        }
    }

    /// The mode's name, as the palette's legend lists it.
    public var title: String {
        switch self {
        case .text: "Search Text"
        case .commands: "Commands"
        case .git: "Git"
        case .files: "Files"
        case .line: "Go to Line"
        case .terminal: "Run in Terminal"
        case .settings: "Settings"
        case .tofu: "OpenTofu"
        }
    }

    /// What the field says while the mode's argument is empty.
    public var placeholder: String {
        switch self {
        case .text: "Search text, or type > # / : $ ~ % for more"
        case .commands: "Run a command"
        case .git: "git command: add .  commit -m message  push"
        case .files: "File name, or a path like envs/prod/main"
        case .line: "Line, or line:column"
        case .terminal: "Command to run in the terminal"
        case .settings: "Search settings"
        case .tofu: "tofu command (plan, validate…), or a resource to find in state"
        }
    }

    /// The mode a prefix character selects.
    public static func mode(for prefix: Character) -> PaletteMode? {
        allCases.first { $0.prefix == prefix }
    }
}

/// The palette's text split into its mode and the argument after the
/// prefix.
public struct PaletteInput: Equatable, Sendable {
    public let mode: PaletteMode
    /// The text after the prefix, leading spaces removed (`> new folder`
    /// and `>new folder` are the same). For text mode, the text as typed.
    public let argument: String

    /// Reads `text`. A leading space escapes a prefix: ` #include` searches
    /// text for `#include`.
    public init(_ text: String) {
        if let first = text.first, let mode = PaletteMode.mode(for: first) {
            self.mode = mode
            argument = String(text.dropFirst().drop { $0 == " " })
        } else if text.first == " ", let second = text.dropFirst().first, PaletteMode.mode(for: second) != nil {
            mode = .text
            argument = String(text.dropFirst())
        } else {
            mode = .text
            argument = text
        }
    }

    /// The text that selects `mode` with `argument`: the field's text when
    /// a shortcut switches the mode (Command-P turns `vpc` into `/vpc`).
    /// A text argument that starts with a prefix character gets the
    /// escaping space.
    public static func text(_ mode: PaletteMode, argument: String) -> String {
        if let prefix = mode.prefix { return String(prefix) + argument }
        if let first = argument.first, PaletteMode.mode(for: first) != nil { return " " + argument }
        return argument
    }

    /// Whether there is anything after the prefix.
    public var hasArgument: Bool {
        !argument.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// A line and optional column for the `:` mode, as `12` or `12:5`.
public struct LinePosition: Equatable, Sendable {
    public let line: Int
    public let column: Int?

    public init(line: Int, column: Int?) {
        self.line = line
        self.column = column
    }

    /// Nil unless `text` is a positive line, optionally `:` and a positive
    /// column (extra leading colons are allowed: `::12`).
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces).drop { $0 == ":" }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              let line = Int(parts[0]), line > 0 else { return nil }
        if parts.count == 2 {
            guard let column = Int(parts[1]), column > 0 else { return nil }
            self.column = column
        } else {
            column = nil
        }
        self.line = line
    }
}

/// Matches a palette query against a title, word by word: every word of
/// the query must fuzzy-match the title (`FuzzyMatch`), in any order, so
/// `new folder` and `folder new` both find "New Folder…".
public enum PaletteMatch {
    /// Nil when some word doesn't match. The score is the words' total;
    /// the positions are every matched character, sorted, for highlighting.
    public static func match(_ query: String, in title: String) -> FuzzyMatch.Result? {
        let words = query.split(whereSeparator: \.isWhitespace)
        var score = 0
        var positions = Set<Int>()
        for word in words {
            guard let result = FuzzyMatch.match(String(word), in: title) else { return nil }
            score += result.score
            positions.formUnion(result.positions)
        }
        return FuzzyMatch.Result(score: score, positions: positions.sorted())
    }
}

/// Splits a command line into words as a POSIX shell does for the simple
/// cases: spaces separate words, single quotes keep everything literally,
/// double quotes keep spaces (a backslash escapes `"`, `\` and `$` inside
/// them), and a backslash outside quotes escapes the next character.
///
/// The palette's `#` and `%` modes run git and tofu with these words,
/// without a shell, so `commit -m "fix vpc"` passes one message argument.
/// Variables, globs and operators are not expanded: they reach the
/// program as typed. An unclosed quote ends at the end of the line.
public enum ShellWords {
    public static func split(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        var quote: Character?
        var escaping = false
        for char in line {
            if escaping {
                if quote == "\"" && !"\"\\$`".contains(char) { current.append("\\") }
                current.append(char)
                escaping = false
                continue
            }
            switch (quote, char) {
            case ("'", "'"), ("\"", "\""):
                quote = nil
            case ("'", _):
                current.append(char)
            case (_, "\\"):
                escaping = true
                inWord = true
            case (nil, "'"), (nil, "\""):
                quote = char
                inWord = true
            case (nil, _) where char.isWhitespace:
                if inWord { words.append(current) }
                current = ""
                inWord = false
            default:
                current.append(char)
                inWord = true
            }
        }
        if escaping { current.append("\\") }
        if inWord { words.append(current) }
        return words
    }
}
