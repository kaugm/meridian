import Foundation

/// What the Power Menu does with its text (ADR 0032, ADR 0041), picked by
/// the text's first character.
///
/// The Power Menu is a popup in the middle of the window with one line to
/// type on: with no prefix it searches the text in the project's files, so
/// Command-F keeps working; a prefix turns it into one of the other modes.
/// Keeping the modes on one line, chosen by typing, needs no scope buttons
/// (the UI stays flat) and no mouse.
public enum PaletteMode: String, CaseIterable, Sendable {
    /// No prefix: text in the files.
    case text
    /// `@`: the project's files, all of them until a name (or a path, when
    /// the query has a `/`) narrows them, to open one in a tab.
    case findFile
    /// `>`: the app's actions (New Folder, Push, Plan…).
    case commands
    /// `#`: a git command line (`add .`, `commit -m …`, `push`), or a
    /// commit to find by its message or hash.
    case git
    /// `/`: files by name, or by path when the query has a `/`, then by
    /// the text in them; `/old => new` replaces that text.
    case files
    /// `:`: a view to go to (`:git`), or a line (and column) in the
    /// selected editor tab (`:42`).
    case goTo
    /// `$`: a shell command typed into the terminal.
    case terminal
    /// `~`: settings.
    case settings
    /// `%`: a tofu command line, or a search of the OpenTofu state's
    /// resources and outputs.
    case tofu

    /// The character that selects the mode; nil for text, the default.
    public var prefix: Character? {
        switch self {
        case .text: nil
        case .findFile: "@"
        case .commands: ">"
        case .git: "#"
        case .files: "/"
        case .goTo: ":"
        case .terminal: "$"
        case .settings: "~"
        case .tofu: "%"
        }
    }

    /// The mode's name, as the legend and the status line show it.
    public var title: String {
        switch self {
        case .text: "Search Text"
        case .findFile: "Find File"
        case .commands: "Commands"
        case .git: "Git"
        case .files: "Search and Replace"
        case .goTo: "Go To"
        case .terminal: "Terminal"
        case .settings: "Settings"
        case .tofu: "OpenTofu"
        }
    }

    /// What the field says while the mode's argument is empty.
    public var placeholder: String {
        switch self {
        case .text: "Search text, or start with @ / : > # $ ~ %"
        case .findFile: "File name or path; Return opens it in a tab"
        case .commands: "Run a command"
        case .git: "add .  commit -m message  push, or a commit message or hash"
        case .files: "File name or text; old => new replaces"
        case .goTo: "tree  term  git  tofu, or a line number"
        case .terminal: "Command to run in the terminal"
        case .settings: "Search settings"
        case .tofu: "plan  validate  fmt, or a resource or output in the state"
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
    /// text for `#include`. Another prefix right after `>` takes over, so
    /// `:git` and `/vpc` can be typed into a menu opened on commands
    /// (no action's title starts with one).
    public init(_ text: String) {
        var text = Substring(text)
        while text.first == ">", let second = text.dropFirst().first, PaletteMode.mode(for: second) != nil {
            text = text.dropFirst()
        }
        if let first = text.first, let mode = PaletteMode.mode(for: first) {
            self.mode = mode
            argument = String(text.dropFirst().drop { $0 == " " })
        } else if text.first == " ", let second = text.dropFirst().first, PaletteMode.mode(for: second) != nil {
            mode = .text
            argument = String(text.dropFirst())
        } else {
            mode = .text
            argument = String(text)
        }
    }

    /// The text that selects `mode` with `argument`: the field's text when
    /// a shortcut switches the mode (Command-P turns `vpc` into `@vpc`).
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

/// The `/` mode's `old => new`: the text to find and what replaces it.
///
/// The arrow counts only between spaces (or at the end, while the
/// replacement is still to come), so `a=>b` is text to find; `\\=>`
/// stands for an arrow that is itself looked for.
public struct PaletteReplacement: Equatable, Sendable {
    /// The text to find, trimmed.
    public let find: String
    /// What replaces it, trimmed; nil without an arrow, empty when nothing
    /// follows it.
    public let replacement: String?

    public init(_ argument: String) {
        var find = argument
        var replacement: String?
        var start = argument.startIndex
        while let arrow = argument.range(of: "=>", range: start..<argument.endIndex) {
            let before = argument[..<arrow.lowerBound]
            let after = argument[arrow.upperBound...]
            if before.last?.isWhitespace == true, after.first.map(\.isWhitespace) ?? true,
               !before.allSatisfy(\.isWhitespace) {
                find = String(before)
                replacement = after.trimmingCharacters(in: .whitespaces)
                break
            }
            start = arrow.upperBound
        }
        self.find = find.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\=>", with: "=>")
        self.replacement = replacement
    }
}

/// A view the `:` mode goes to, as in Vim's command line.
public enum PaletteView: String, CaseIterable, Sendable {
    case tree, term, git, tofu

    /// The views whose name starts with `text` (any case), all of them
    /// when it is empty.
    public static func matching(_ text: String) -> [PaletteView] {
        let word = text.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.filter { $0.rawValue.hasPrefix(word) }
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
