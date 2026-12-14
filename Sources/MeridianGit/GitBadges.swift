import Foundation

/// The Files tree's git badges: one status per changed file, and for each
/// folder the most significant status among the files under it (a folder
/// "rolls up" its contents, as VS Code's explorer does), so a change deep in
/// a collapsed folder still shows at the top.
///
/// Paths are relative to the project folder, which may sit below the
/// repository's top level (`prefix`, from `git rev-parse --show-prefix`);
/// changes outside it are left out.
public struct GitBadges: Equatable, Sendable {
    /// Changed files, and untracked folders git lists whole.
    public var files: [String: GitFileStatus]
    /// Every folder with a change somewhere below it.
    public var folders: [String: GitFileStatus]

    public init(files: [String: GitFileStatus] = [:], folders: [String: GitFileStatus] = [:]) {
        self.files = files
        self.folders = folders
    }

    public static let empty = GitBadges()

    /// The badge for a tree row: its own status, else its roll-up.
    public func status(for path: String) -> GitFileStatus? {
        files[path] ?? folders[path]
    }

    /// Builds the badges from `status`. A file's badge is its conflict, else
    /// its work tree change, else its staged change.
    public init(status: GitStatus, prefix: String) {
        var files: [String: GitFileStatus] = [:]
        var folders: [String: GitFileStatus] = [:]
        for entry in status.entries where entry.kind != .ignored {
            guard let badge = entry.unstaged ?? entry.staged else { continue }
            guard var path = Self.relative(entry.path, prefix: prefix) else { continue }
            if path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty else { continue }
            files[path] = Self.stronger(files[path], badge)
            var folder = (path as NSString).deletingLastPathComponent
            while !folder.isEmpty {
                folders[folder] = Self.stronger(folders[folder], badge)
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        self.files = files
        self.folders = folders
    }

    /// `path` (from the top level) relative to the project folder, or nil
    /// if it lies outside it.
    public static func relative(_ path: String, prefix: String) -> String? {
        guard !prefix.isEmpty else { return path }
        let folder = prefix.hasSuffix("/") ? prefix : prefix + "/"
        return path.hasPrefix(folder) ? String(path.dropFirst(folder.count)) : nil
    }

    private static func stronger(_ current: GitFileStatus?, _ new: GitFileStatus) -> GitFileStatus {
        guard let current else { return new }
        return new.rank > current.rank ? new : current
    }
}
