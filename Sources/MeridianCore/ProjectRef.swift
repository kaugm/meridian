import Foundation

/// Identifies the project shown in one window: the value of the app's
/// `WindowGroup(for: ProjectRef.self)`.
///
/// SwiftUI focuses an existing window when asked to open a value it already
/// shows, so the path is canonical (absolute, standardized, symlinks
/// resolved): `mrd .`, `mrd ~/infra` and a Finder drop of the same folder all
/// produce the same value and land in the same window. `instance` tells apart
/// extra windows for one folder opened with `mrd --new-window`; the first
/// window of a folder is instance 0.
public struct ProjectRef: Codable, Hashable, Sendable {
    /// The canonical absolute path of the project folder.
    public let path: String
    /// 0 for a folder's main window, 1… for windows from `--new-window`.
    public let instance: Int

    /// Creates a reference, canonicalizing `path` so equal folders compare equal.
    public init(path: String, instance: Int = 0) {
        self.path = ProjectRef.canonicalPath(path)
        self.instance = instance
    }

    /// The project folder as a file URL.
    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    /// The folder's name, used as the window title.
    public var name: String {
        let last = url.lastPathComponent
        return last.isEmpty ? path : last
    }

    /// The path with the home directory shortened to `~`, for subtitles and menus.
    public var displayPath: String { ProjectRef.abbreviate(path) }

    // MARK: Paths

    /// Makes `path` absolute against `base` (default: the process's working
    /// directory), expands `~`, removes `.`/`..` and resolves symlinks.
    public static func canonicalPath(_ path: String, relativeTo base: String? = nil) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let absolute: URL
        if expanded.hasPrefix("/") {
            absolute = URL(fileURLWithPath: expanded)
        } else {
            let cwd = base ?? FileManager.default.currentDirectoryPath
            absolute = URL(fileURLWithPath: cwd, isDirectory: true).appendingPathComponent(expanded)
        }
        var result = absolute.standardizedFileURL.resolvingSymlinksInPath().path
        while result.count > 1 && result.hasSuffix("/") { result.removeLast() }
        return result
    }

    /// Shortens the home directory prefix of `path` to `~`.
    public static func abbreviate(_ path: String, home: String = NSHomeDirectory()) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Whether `path` exists and is a directory (following symlinks).
    public static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
}
