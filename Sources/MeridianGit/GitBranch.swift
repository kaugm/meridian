import Foundation

/// A local or remote-tracking branch, for the status bar's branch popup:
/// switch to it, see how it stands against its upstream, and when it last
/// changed. Read with one `git for-each-ref`, newest first.
public struct GitBranch: Equatable, Hashable, Sendable, Identifiable {
    /// The short name (`main`, `origin/feature/x`).
    public var name: String
    public var isRemote: Bool
    /// The checked-out branch.
    public var isCurrent: Bool
    public var upstream: String?
    public var ahead: Int
    public var behind: Int
    /// The upstream is set but gone from the remote.
    public var isGone: Bool
    public var shortHash: String
    public var date: Date
    /// The tip commit's subject line.
    public var subject: String

    public var id: String { (isRemote ? "remote:" : "local:") + name }

    public init(name: String, isRemote: Bool = false, isCurrent: Bool = false, upstream: String? = nil,
                ahead: Int = 0, behind: Int = 0, isGone: Bool = false, shortHash: String = "",
                date: Date = Date(timeIntervalSince1970: 0), subject: String = "") {
        self.name = name
        self.isRemote = isRemote
        self.isCurrent = isCurrent
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.isGone = isGone
        self.shortHash = shortHash
        self.date = date
        self.subject = subject
    }

    /// For a remote branch, the local name `git switch` would create
    /// (`origin/feature/x` → `feature/x`).
    public var localName: String {
        guard isRemote, let slash = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: slash)...])
    }

    // MARK: Reading

    /// Fields separated by a unit separator, which no ref name or subject holds.
    private static let separator = "\u{1F}"

    /// `git for-each-ref` over local and remote branches, newest first.
    public static let listArguments = [
        "for-each-ref", "--sort=-committerdate",
        "--format=" + ["%(HEAD)", "%(refname)", "%(refname:short)", "%(upstream:short)", "%(upstream:track)",
                       "%(objectname:short)", "%(committerdate:unix)", "%(contents:subject)"]
            .joined(separator: "%1f"),
        "refs/heads", "refs/remotes",
    ]

    /// Parses `listArguments` output, skipping `origin/HEAD`-style symbolic refs.
    public static func parseList(_ output: String) -> [GitBranch] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: Character(separator), omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 8 else { return nil }
            let ref = fields[1]
            let isRemote = ref.hasPrefix("refs/remotes/")
            if isRemote && ref.hasSuffix("/HEAD") { return nil }
            var branch = GitBranch(name: fields[2], isRemote: isRemote, isCurrent: fields[0] == "*",
                                   upstream: fields[3].isEmpty ? nil : fields[3], shortHash: fields[5],
                                   date: Date(timeIntervalSince1970: TimeInterval(fields[6]) ?? 0),
                                   subject: fields[7...].joined(separator: separator))
            let track = fields[4]
            if track == "[gone]" { branch.isGone = true }
            for part in track.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",") {
                let words = part.split(separator: " ")
                guard words.count == 2, let count = Int(words[1]) else { continue }
                if words[0] == "ahead" { branch.ahead = count }
                if words[0] == "behind" { branch.behind = count }
            }
            return branch
        }
    }

    // MARK: Names

    /// Why `name` can't be a new branch's name, or nil if it can: git's
    /// `check-ref-format` rules, checked as the user types so the dialog
    /// can say what's wrong before git does.
    public static func problem(withName name: String, existing: [GitBranch] = []) -> String? {
        if name.isEmpty { return "Enter a name." }
        if existing.contains(where: { !$0.isRemote && $0.name == name }) { return "A branch named \(name) already exists." }
        if name.contains(where: { $0.isWhitespace }) { return "Names can’t contain spaces." }
        let forbidden: Set<Character> = ["~", "^", ":", "?", "*", "[", "\\"]
        if let bad = name.first(where: { forbidden.contains($0) || $0.asciiValue.map { $0 < 32 || $0 == 127 } == true }) {
            return "Names can’t contain “\(bad)”."
        }
        if name.hasPrefix("-") { return "Names can’t start with “-”." }
        if name.hasPrefix("/") || name.hasSuffix("/") || name.contains("//") { return "Slashes must separate words." }
        if name.contains("..") { return "Names can’t contain “..”." }
        if name.contains("@{") || name == "@" { return "Names can’t contain “@{”." }
        if name.hasSuffix(".") || name.hasSuffix(".lock") { return "Names can’t end with “.” or “.lock”." }
        if name.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return "Parts can’t start with “.”." }
        return nil
    }
}
