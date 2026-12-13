import Foundation

/// What a repository's `HEAD` points at, read straight from the file
/// rather than through `git`, so the status bar can name the branch
/// cheaply and on every change of the git folder. The full git adapter
/// (status, branches, history) arrives with Phases 06 and 07 and runs
/// `git` through `Exec`; this only reads one small file.
public enum GitHead: Equatable, Sendable {
    /// On a branch, by its short name (`main`, `feature/x`).
    case branch(String)
    /// Detached at a commit, by its abbreviated hash.
    case detached(String)

    /// The name the status bar shows.
    public var displayName: String {
        switch self {
        case .branch(let name): name
        case .detached(let hash): hash
        }
    }

    /// The git folder of the repository containing `directory`: the nearest
    /// `.git` folder at or above it, or the folder a `.git` file points to
    /// (worktrees and submodules write `gitdir: <path>` there). Nil outside
    /// a repository.
    public static func gitDirectory(containing directory: URL) -> URL? {
        let fileManager = FileManager.default
        var current = directory.standardizedFileURL
        while true {
            let candidate = current.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return candidate }
                if let text = try? String(contentsOf: candidate, encoding: .utf8),
                   let pointer = parseGitDirPointer(text) {
                    let target = pointer.hasPrefix("/")
                        ? URL(fileURLWithPath: pointer)
                        : current.appendingPathComponent(pointer)
                    return target.standardizedFileURL
                }
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return nil }
            current = parent
        }
    }

    /// Reads `HEAD` in `gitDirectory`. Nil if it is missing or unreadable.
    public static func read(gitDirectory: URL) -> GitHead? {
        guard let text = try? String(contentsOf: gitDirectory.appendingPathComponent("HEAD"), encoding: .utf8)
        else { return nil }
        return parse(text)
    }

    /// Parses the contents of a `HEAD` file: `ref: refs/heads/<name>` or a
    /// bare commit hash.
    public static func parse(_ text: String) -> GitHead? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.hasPrefix("ref:") {
            let ref = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
            let prefix = "refs/heads/"
            return .branch(ref.hasPrefix(prefix) ? String(ref.dropFirst(prefix.count)) : ref)
        }
        guard line.count >= 7, line.allSatisfy(\.isHexDigit) else { return nil }
        return .detached(String(line.prefix(7)))
    }

    /// The path in a `.git` file's `gitdir: <path>` line.
    static func parseGitDirPointer(_ text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("gitdir:") else { return nil }
        let path = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
        return path.isEmpty ? nil : path
    }
}
