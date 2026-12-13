import Darwin

/// Paths git ignores in a project, from one `git ls-files -o -i
/// --exclude-standard --directory -z` call (ARCHITECTURE §4, Files).
///
/// Asking git for the *ignored* paths, rather than for every visible file,
/// keeps the answer small: `--directory` reports an ignored folder such as
/// `node_modules/` as one line without descending into it, so a repo with a
/// huge ignored tree costs no more than one without. The tree treats
/// everything inside a listed folder as ignored too.
public struct IgnoredPaths: Equatable, Sendable {
    /// Relative paths, folders without their trailing slash.
    public private(set) var paths: Set<String>

    public init(paths: Set<String> = []) {
        self.paths = paths
    }

    /// Parses NUL-separated `git ls-files -z` output.
    public init(gitOutput: String) {
        var paths = Set<String>()
        for item in gitOutput.split(separator: "\0") {
            var path = String(item)
            while path.hasSuffix("/") { path.removeLast() }
            if !path.isEmpty { paths.insert(path) }
        }
        self.paths = paths
    }

    /// The arguments for the git call this parses.
    public static let gitArguments = ["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"]

    /// Whether git ignores exactly this path. Callers check ancestors by
    /// passing the parent's ignored state down (`FileVisibility`).
    public func contains(_ path: String) -> Bool {
        paths.contains(path)
    }
}

/// Decides which entries the file tree shows: hidden files, git-ignored
/// files, the built-in excludes and `.meridian.toml`'s `[files] exclude`.
///
/// "Ignored" covers both git's rules and the excludes, and Show Ignored
/// Files reveals them (dimmed). Outside a git repo the built-in excludes are
/// what keeps `node_modules` and `.terraform` out of the way.
public struct FileVisibility: Equatable, Sendable {
    /// Folders hidden as if ignored, in or out of a repo.
    public static let builtInExcludes = [".terraform", "node_modules"]
    /// Never shown: git's own folder and Finder's litter.
    public static let alwaysHidden: Set<String> = [".git", ".DS_Store"]

    public var showHidden: Bool
    public var showIgnored: Bool
    public var ignored: IgnoredPaths
    /// Names or globs (`*.tfstate.backup`, `docs/build`): a pattern with a
    /// `/` matches the relative path, otherwise the name.
    public var excludes: [String]

    public init(showHidden: Bool = false, showIgnored: Bool = false,
                ignored: IgnoredPaths = IgnoredPaths(), excludes: [String] = FileVisibility.builtInExcludes) {
        self.showHidden = showHidden
        self.showIgnored = showIgnored
        self.ignored = ignored
        self.excludes = excludes
    }

    /// Whether `entry` is ignored, given whether its parent folder is.
    public func isIgnored(_ entry: FileEntry, parentIgnored: Bool) -> Bool {
        parentIgnored || ignored.contains(entry.path) || isExcluded(entry)
    }

    /// Whether the tree lists `entry` at all.
    public func isVisible(_ entry: FileEntry, ignored isIgnored: Bool) -> Bool {
        if Self.alwaysHidden.contains(entry.name) { return false }
        if entry.isHidden && !showHidden { return false }
        if isIgnored && !showIgnored { return false }
        return true
    }

    private func isExcluded(_ entry: FileEntry) -> Bool {
        for pattern in excludes {
            if pattern.contains("/") {
                var trimmed = pattern
                while trimmed.hasSuffix("/") { trimmed.removeLast() }
                if fnmatch(trimmed, entry.path, FNM_PATHNAME) == 0 { return true }
            } else if fnmatch(pattern, entry.name, 0) == 0 {
                return true
            }
        }
        return false
    }
}
