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
    /// The paths in `paths` that git reported as whole folders.
    public private(set) var folders: Set<String>

    public init(paths: Set<String> = [], folders: Set<String> = []) {
        self.paths = paths
        self.folders = folders
    }

    /// Parses NUL-separated `git ls-files -z` output, where folders end in
    /// a slash.
    public init(gitOutput: String) {
        var paths = Set<String>()
        var folders = Set<String>()
        for item in gitOutput.split(separator: "\0") {
            var path = String(item)
            let isFolder = path.hasSuffix("/")
            while path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty else { continue }
            paths.insert(path)
            if isFolder { folders.insert(path) }
        }
        self.init(paths: paths, folders: folders)
    }

    /// Ignored files that sit outside any ignored folder: `terraform.tfvars`,
    /// `.terraform.lock.hcl`, `.env`. The search's file index (git's list
    /// of files it does not ignore) leaves them out, so a file-type search
    /// adds them back (ADR 0023). Files inside ignored folders such as
    /// `.venv/` or `build/` are never listed here, which keeps them out.
    public var looseFiles: Set<String> {
        paths.subtracting(folders)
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
/// Files reveals them (dimmed). Files git ignores one by one, outside any
/// ignored folder, show dimmed either way (`isLooseIgnoredFile`). Outside a git repo the built-in excludes are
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

    /// Whether the tree lists `entry` at all. `parentIgnored` is whether
    /// its folder is ignored, which decides whether an ignored file is a
    /// loose one (shown anyway, dimmed) or part of an ignored folder.
    public func isVisible(_ entry: FileEntry, ignored isIgnored: Bool, parentIgnored: Bool = false) -> Bool {
        if Self.alwaysHidden.contains(entry.name) { return false }
        if entry.isHidden && !showHidden { return false }
        if isIgnored && !showIgnored && !isLooseIgnoredFile(entry, parentIgnored: parentIgnored) { return false }
        return true
    }

    /// Whether git ignores `entry` as a file of its own: not a folder, not
    /// inside an ignored folder and not hidden by the excludes. Infra repos
    /// ignore files they still work with (`.terraform.lock.hcl`,
    /// `*.tfvars`, `.env`), so the tree shows these dimmed even with Show
    /// Ignored Files off; ignored folders (`.venv/`, `build/`) stay hidden,
    /// which keeps vendored trees out of the way.
    public func isLooseIgnoredFile(_ entry: FileEntry, parentIgnored: Bool) -> Bool {
        !entry.isDirectory && !parentIgnored && ignored.contains(entry.path) && !isExcluded(entry)
    }

    /// Whether the tree would show `path` (relative, every component
    /// checked as the tree would on its way down).
    public func shows(_ path: String) -> Bool {
        var prefix = ""
        var ignored = false
        let components = path.split(separator: "/")
        for (offset, component) in components.enumerated() {
            prefix = FileEntry.join(prefix, String(component))
            let isLast = offset == components.count - 1
            let entry = FileEntry(name: String(component), path: prefix, isDirectory: !isLast)
            let parentIgnored = ignored
            ignored = isIgnored(entry, parentIgnored: parentIgnored)
            if !isVisible(entry, ignored: ignored, parentIgnored: parentIgnored) { return false }
        }
        return true
    }

    /// Whether git ignores the folder at `path` (relative), or a folder
    /// above it; the excludes and Show Ignored Files don't count. Changes
    /// in such a folder can't change git's status or ignore rules, so the
    /// window doesn't ask git again for them (Phase 13).
    public func gitIgnoresFolder(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        var rules = self
        rules.excludes = []
        rules.showIgnored = false
        rules.showHidden = true
        // A child of the folder is hidden exactly when the folder, or one
        // above it, is ignored.
        return !rules.shows(path + "/-")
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
