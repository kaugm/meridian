import Foundation

/// One commit in the History view: enough to draw its row (subject, author,
/// date, refs) and to open its detail. Read in pages by `GitLog`.
public struct GitCommit: Equatable, Hashable, Sendable, Identifiable {
    /// The full hash, which identifies the commit everywhere else.
    public var hash: String
    public var shortHash: String
    /// Parent hashes, first parent first; two or more for a merge.
    public var parents: [String]
    public var authorName: String
    public var authorEmail: String
    /// When the author made the change (`%at`), which is what people mean
    /// by a commit's date; the committer date is in the detail.
    public var date: Date
    /// Branches and tags pointing here, as `%D` lists them
    /// (`HEAD -> main`, `origin/main`, `tag: v1.0`).
    public var refs: [String]
    public var subject: String

    public var id: String { hash }
    public var isMerge: Bool { parents.count > 1 }

    public init(hash: String, shortHash: String = "", parents: [String] = [], authorName: String = "",
                authorEmail: String = "", date: Date = Date(timeIntervalSince1970: 0), refs: [String] = [],
                subject: String = "") {
        self.hash = hash
        self.shortHash = shortHash.isEmpty ? String(hash.prefix(7)) : shortHash
        self.parents = parents
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.date = date
        self.refs = refs
        self.subject = subject
    }
}

/// Reading history a page at a time (ARCHITECTURE §4, Git): `git log` with
/// NUL-separated fields, `--max-count` and `--skip`, in git's default order
/// so the first page of a 100k-commit history comes back at once (no
/// `--topo-order` or `--graph`, which must walk everything first).
public enum GitLog {
    /// How many commits one page holds.
    public static let pageSize = 200

    /// What the History view's filter field narrows to.
    public struct Filter: Equatable, Hashable, Sendable {
        public enum Kind: String, CaseIterable, Sendable {
            /// Words in the commit message (`--grep`).
            case message
            /// The author's name or email (`--author`).
            case author
            /// Commits that touched a file or folder (a pathspec).
            case path

            public var title: String {
                switch self {
                case .message: "Message"
                case .author: "Author"
                case .path: "Path"
                }
            }
        }

        public var kind: Kind
        public var text: String

        public init(_ kind: Kind, _ text: String) {
            self.kind = kind
            self.text = text
        }

        /// A filter with no text matches everything.
        public var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The fields of one commit, in order. Each is followed by a NUL, which
    /// no name, subject or ref can hold.
    static let fields = ["%H", "%h", "%P", "%an", "%ae", "%at", "%D", "%s"]

    /// `git log` arguments for one page of `revision` (`HEAD`, or a range
    /// such as `@{u}..HEAD` for outgoing commits), filtered.
    public static func arguments(revision: String = "HEAD", skip: Int = 0, limit: Int = pageSize,
                                 filter: Filter? = nil) -> [String] {
        var arguments = ["-c", "core.quotePath=false", "log", "--no-color",
                         "--format=tformat:" + fields.map { $0 + "%x00" }.joined(),
                         "--max-count=\(limit)"]
        if skip > 0 { arguments.append("--skip=\(skip)") }
        var paths: [String] = []
        if let filter, !filter.isEmpty {
            let text = filter.text.trimmingCharacters(in: .whitespaces)
            switch filter.kind {
            // Plain words, any case: a dot or bracket in the text means itself.
            case .message: arguments += ["--regexp-ignore-case", "--fixed-strings", "--grep=" + text]
            case .author: arguments += ["--regexp-ignore-case", "--fixed-strings", "--author=" + text]
            case .path: paths = [text]
            }
        }
        return arguments + [revision, "--"] + paths
    }

    /// What the Power Menu's commit search reads: `HEAD` and every branch
    /// and tag, so a commit is found whatever is checked out. Stashes are
    /// left out.
    static let everywhere = ["HEAD", "--branches", "--tags", "--remotes"]

    /// `git log` arguments for the commits whose message contains `text`,
    /// in any case, on any branch.
    public static func searchArguments(message text: String, limit: Int) -> [String] {
        let one = arguments(limit: limit, filter: Filter(.message, text))
        // Everything but the revision and the `--` after it.
        return Array(one.dropLast(2)) + everywhere + ["--"]
    }

    /// `git log` arguments for the one commit whose hash starts with
    /// `hash`. git fails when there is none, or more than one.
    public static func searchArguments(hash: String) -> [String] {
        arguments(revision: hash + "^{commit}", limit: 1)
    }

    /// Whether `text` can be a commit's hash or the start of one: four
    /// characters, git's shortest, up to a SHA-256's 64.
    public static func looksLikeHash(_ text: String) -> Bool {
        (4...64).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// Parses `arguments` output: eight NUL-terminated fields per commit,
    /// with the newline `tformat` adds before each following commit. An
    /// incomplete last record (output cut short) is dropped.
    public static func parse(_ output: String) -> [GitCommit] {
        let tokens = output.split(separator: "\0", omittingEmptySubsequences: false)
        var commits: [GitCommit] = []
        commits.reserveCapacity(tokens.count / fields.count)
        var index = 0
        while index + fields.count <= tokens.count {
            let hash = tokens[index].drop(while: { $0 == "\n" })
            guard !hash.isEmpty else { break }
            let record = tokens[index..<(index + fields.count)].map(String.init)
            commits.append(GitCommit(
                hash: String(hash),
                shortHash: record[1],
                parents: record[2].split(separator: " ").map(String.init),
                authorName: record[3],
                authorEmail: record[4],
                date: Date(timeIntervalSince1970: TimeInterval(record[5]) ?? 0),
                refs: parseRefs(record[6]),
                subject: record[7]))
            index += fields.count
        }
        return commits
    }

    /// Splits `%D` (`HEAD -> main, origin/main, tag: v1`) into its refs.
    public static func parseRefs(_ decoration: String) -> [String] {
        decoration.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

// MARK: - Commit detail

/// What the commit detail shows (`git show`): the full header and message,
/// and the files the commit changed, each of which opens its diff.
public struct GitCommitDetail: Equatable, Sendable {
    /// A file the commit changed, against its first parent.
    public struct ChangedFile: Equatable, Hashable, Sendable, Identifiable {
        public var status: GitFileStatus
        /// The path after the commit (for a deletion, the path removed).
        public var path: String
        /// For renames and copies, the path before.
        public var oldPath: String?
        public var similarity: Int?

        public var id: String { (oldPath.map { $0 + " → " } ?? "") + path }

        public init(status: GitFileStatus, path: String, oldPath: String? = nil, similarity: Int? = nil) {
            self.status = status
            self.path = path
            self.oldPath = oldPath
            self.similarity = similarity
        }
    }

    public var commit: GitCommit
    public var committerName: String
    public var committerEmail: String
    public var committerDate: Date
    /// The whole message, subject and body, without trailing blank lines.
    public var message: String
    public var files: [ChangedFile]

    public init(commit: GitCommit, committerName: String = "", committerEmail: String = "",
                committerDate: Date = Date(timeIntervalSince1970: 0), message: String = "",
                files: [ChangedFile] = []) {
        self.commit = commit
        self.committerName = committerName
        self.committerEmail = committerEmail
        self.committerDate = committerDate
        self.message = message
        self.files = files
    }

    /// The message after its subject line, if any.
    public var body: String {
        let parts = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        return parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    // MARK: Header

    static let headerFields = ["%H", "%h", "%P", "%an", "%ae", "%at", "%D", "%cn", "%ce", "%ct", "%B"]

    /// `git show` for the header and message only (`-s`: no diff).
    public static func headerArguments(hash: String) -> [String] {
        ["show", "-s", "--no-color", "--format=format:" + headerFields.joined(separator: "%x00"), hash]
    }

    /// Parses `headerArguments` output (the message last, so it may hold
    /// anything but a NUL). Nil if the output has too few fields.
    public static func parseHeader(_ output: String) -> GitCommitDetail? {
        let fields = output.split(separator: "\0", maxSplits: headerFields.count - 1, omittingEmptySubsequences: false)
            .map(String.init)
        guard fields.count == headerFields.count, !fields[0].isEmpty else { return nil }
        let commit = GitCommit(hash: fields[0], shortHash: fields[1],
                               parents: fields[2].split(separator: " ").map(String.init),
                               authorName: fields[3], authorEmail: fields[4],
                               date: Date(timeIntervalSince1970: TimeInterval(fields[5]) ?? 0),
                               refs: GitLog.parseRefs(fields[6]),
                               subject: fields[10].split(separator: "\n", maxSplits: 1).first.map(String.init) ?? "")
        return GitCommitDetail(commit: commit, committerName: fields[7], committerEmail: fields[8],
                               committerDate: Date(timeIntervalSince1970: TimeInterval(fields[9]) ?? 0),
                               message: fields[10].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Files

    /// The trees a commit is compared between: its first parent and itself
    /// (so a merge shows its own changes, as `git log --first-parent -p`
    /// would), or for the first commit, itself against nothing (`--root`).
    static func trees(of commit: GitCommit) -> [String] {
        commit.parents.first.map { [$0, commit.hash] } ?? ["--root", commit.hash]
    }

    /// The files `commit` changed against its first parent, renames found.
    public static func filesArguments(commit: GitCommit) -> [String] {
        ["-c", "core.quotePath=false", "diff-tree", "-r", "-z", "--no-commit-id", "--name-status", "-M"]
            + trees(of: commit)
    }

    /// Parses `filesArguments` output: `M\0path\0`, or `R087\0old\0new\0`
    /// for renames and copies.
    public static func parseFiles(_ output: String) -> [ChangedFile] {
        let tokens = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var files: [ChangedFile] = []
        var index = 0
        while index + 1 < tokens.count {
            let code = tokens[index].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let letter = code.first, let status = GitFileStatus(code: letter) else {
                index += 1
                continue
            }
            if (status == .renamed || status == .copied), index + 2 < tokens.count {
                files.append(ChangedFile(status: status, path: tokens[index + 2], oldPath: tokens[index + 1],
                                         similarity: Int(code.dropFirst())))
                index += 3
            } else {
                files.append(ChangedFile(status: status, path: tokens[index + 1]))
                index += 2
            }
        }
        return files
    }

    /// The unified diff of one file in `commit`, against the first parent,
    /// for the inline diff view. Both paths of a rename are given so git
    /// pairs them.
    public static func diffArguments(commit: GitCommit, file: ChangedFile) -> [String] {
        ["-c", "core.quotePath=false", "diff-tree", "-p", "-r", "--no-commit-id", "--no-color", "--no-ext-diff", "-M"]
            + trees(of: commit) + ["--"] + [file.oldPath, file.path].compactMap { $0 }
    }
}
