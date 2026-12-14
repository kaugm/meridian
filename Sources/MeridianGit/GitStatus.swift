import Foundation

/// The working tree's state, parsed from `git status --porcelain=v2 -z
/// --branch`: the branch line (name, upstream, ahead/behind) and one entry
/// per changed path. It feeds the Git pane's Changes view, the Files tree's
/// badges and the status bar's branch and sync items, so all three agree
/// and come from one cheap call (ARCHITECTURE §4, Git).
///
/// `-z` keeps paths unquoted and NUL-separated, so names with spaces,
/// quotes or non-ASCII characters need no unescaping.
public struct GitStatus: Equatable, Sendable {
    /// The `# branch.*` headers.
    public struct Branch: Equatable, Sendable {
        /// The commit `HEAD` points at; nil before the first commit.
        public var commit: String?
        /// The branch name; nil when detached.
        public var head: String?
        /// The upstream's short name (`origin/main`), if one is set.
        public var upstream: String?
        /// Commits to push and to pull. Nil with no upstream, or when the
        /// upstream is set but gone from the remote.
        public var ahead: Int?
        public var behind: Int?

        public init(commit: String? = nil, head: String? = nil, upstream: String? = nil,
                    ahead: Int? = nil, behind: Int? = nil) {
            self.commit = commit
            self.head = head
            self.upstream = upstream
            self.ahead = ahead
            self.behind = behind
        }

        /// Before the first commit (`branch.oid (initial)`).
        public var isUnborn: Bool { commit == nil }

        /// How the branch stands against its upstream, in the status bar's
        /// terms. Nil when detached or before the first commit.
        public var sync: GitSync? {
            guard head != nil, !isUnborn else { return nil }
            guard let upstream else { return .unpublished }
            guard let ahead, let behind else { return .gone(upstream: upstream) }
            return .tracking(upstream: upstream, ahead: ahead, behind: behind)
        }
    }

    /// One path with changes.
    public struct Entry: Hashable, Sendable {
        /// What git says about the path.
        public enum Kind: Hashable, Sendable {
            /// Tracked, with changes in the index (`staged`), the work tree
            /// (`unstaged`) or both.
            case tracked
            /// Both sides changed it in a merge, rebase or cherry-pick.
            case conflicted
            case untracked
            case ignored
        }

        public var kind: Kind
        /// The path from the repository's top level, `/`-separated. An
        /// untracked folder shown whole ends in `/`.
        public var path: String
        /// For renames and copies, where it came from.
        public var originalPath: String?
        /// The change between `HEAD` and the index; nil when none.
        public var staged: GitFileStatus?
        /// The change between the index and the work tree; nil when none.
        public var unstaged: GitFileStatus?
        /// For conflicts, git's two-letter code (`UU`, `AA`, `DU`…).
        public var conflictCode: String?

        public init(kind: Kind, path: String, originalPath: String? = nil, staged: GitFileStatus? = nil,
                    unstaged: GitFileStatus? = nil, conflictCode: String? = nil) {
            self.kind = kind
            self.path = path
            self.originalPath = originalPath
            self.staged = staged
            self.unstaged = unstaged
            self.conflictCode = conflictCode
        }
    }

    public var branch: Branch
    public var entries: [Entry]

    public init(branch: Branch = Branch(), entries: [Entry] = []) {
        self.branch = branch
        self.entries = entries
    }

    /// The arguments for `git` (run at the top level). Ignored files are
    /// left out: the Files tree learns those from its own query.
    public static let arguments = ["-c", "core.quotePath=false", "status", "--porcelain=v2", "-z", "--branch"]

    // MARK: Sections

    /// Files with changes in the index, for the Staged section.
    public var staged: [Entry] { entries.filter { $0.kind == .tracked && $0.staged != nil } }
    /// Files with changes in the work tree, for the Changes section.
    public var unstaged: [Entry] { entries.filter { $0.kind == .tracked && $0.unstaged != nil } }
    public var untracked: [Entry] { entries.filter { $0.kind == .untracked } }
    public var conflicts: [Entry] { entries.filter { $0.kind == .conflicted } }

    /// Whether anything at all differs from `HEAD` (ignored files aside).
    public var isClean: Bool { !entries.contains { $0.kind != .ignored } }

    // MARK: Parsing

    /// Parses porcelain v2 output with `-z`. Unknown records are skipped,
    /// so a newer git adding a header doesn't break the view.
    public static func parse(_ output: String) -> GitStatus {
        var status = GitStatus()
        var records = output.split(separator: "\0", omittingEmptySubsequences: true)[...]
        while let record = records.popFirst() {
            guard let tag = record.first else { continue }
            switch tag {
            case "#":
                parseHeader(record, into: &status.branch)
            case "1":
                // 1 XY sub mH mI mW hH hI path
                let fields = record.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard fields.count == 9 else { continue }
                status.entries.append(tracked(code: fields[1], path: String(fields[8]), original: nil))
            case "2":
                // 2 XY sub mH mI mW hH hI Xscore path NUL origPath
                let fields = record.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                guard fields.count == 10 else { continue }
                let original = records.popFirst().map(String.init)
                status.entries.append(tracked(code: fields[1], path: String(fields[9]), original: original))
            case "u":
                // u XY sub m1 m2 m3 mW h1 h2 h3 path
                let fields = record.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard fields.count == 11 else { continue }
                status.entries.append(Entry(kind: .conflicted, path: String(fields[10]),
                                            unstaged: .conflicted, conflictCode: String(fields[1])))
            case "?":
                status.entries.append(Entry(kind: .untracked, path: String(record.dropFirst(2)), unstaged: .untracked))
            case "!":
                status.entries.append(Entry(kind: .ignored, path: String(record.dropFirst(2))))
            default:
                continue
            }
        }
        return status
    }

    private static func parseHeader(_ record: Substring, into branch: inout Branch) {
        let parts = record.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 3 else { return }
        let value = String(parts[2])
        switch parts[1] {
        case "branch.oid": branch.commit = value == "(initial)" ? nil : value
        case "branch.head": branch.head = value == "(detached)" ? nil : value
        case "branch.upstream": branch.upstream = value
        case "branch.ab":
            let counts = value.split(separator: " ")
            guard counts.count == 2 else { return }
            branch.ahead = Int(counts[0].dropFirst())
            branch.behind = Int(counts[1].dropFirst())
        default: break
        }
    }

    private static func tracked(code: Substring, path: String, original: String?) -> Entry {
        let letters = Array(code)
        let staged = letters.count > 0 ? GitFileStatus(code: letters[0]) : nil
        let unstaged = letters.count > 1 ? GitFileStatus(code: letters[1]) : nil
        return Entry(kind: .tracked, path: path, originalPath: original, staged: staged, unstaged: unstaged)
    }
}

/// How one file differs, as a letter and a word, so states are never told
/// apart by colour alone (Phase 06 acceptance).
public enum GitFileStatus: String, Hashable, Sendable, CaseIterable {
    case modified
    case added
    case deleted
    case renamed
    case copied
    case typeChanged
    case untracked
    case conflicted
    case ignored

    /// Reads one letter of porcelain's `XY` code; nil for `.` (unchanged).
    public init?(code: Character) {
        switch code {
        case "M": self = .modified
        case "A": self = .added
        case "D": self = .deleted
        case "R": self = .renamed
        case "C": self = .copied
        case "T": self = .typeChanged
        case "U": self = .conflicted
        case "?": self = .untracked
        case "!": self = .ignored
        default: return nil
        }
    }

    /// The badge letter, as VS Code shows it.
    public var letter: String {
        switch self {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .typeChanged: "T"
        case .untracked: "U"
        case .conflicted: "!"
        case .ignored: "I"
        }
    }

    /// The word for tooltips and accessibility.
    public var label: String {
        switch self {
        case .modified: "Modified"
        case .added: "Added"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .copied: "Copied"
        case .typeChanged: "Type Changed"
        case .untracked: "Untracked"
        case .conflicted: "Conflicted"
        case .ignored: "Ignored"
        }
    }

    /// Which status wins when a folder rolls up its files' badges: a
    /// conflict matters most, then changes to tracked files, then new files.
    public var rank: Int {
        switch self {
        case .conflicted: 6
        case .modified, .typeChanged, .renamed, .copied: 5
        case .deleted: 4
        case .added: 3
        case .untracked: 2
        case .ignored: 0
        }
    }
}
