import Foundation

/// Where Meridian keeps its own files: `~/Library/Application Support/Meridian/`
/// (REQUIREMENTS, Identity). The app is not sandboxed, so this is the real
/// user folder, not a container.
public enum AppPaths {
    /// `~/Library/Application Support/Meridian`.
    public static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Meridian", isDirectory: true)
    }

    /// The recent-projects list (`RecentProjects`).
    public static var recentsFile: URL { support.appendingPathComponent("recents.json") }

    /// Per-project state files (`ProjectStateStore`), one `<hash>.json` each.
    public static var projectsDirectory: URL { support.appendingPathComponent("projects", isDirectory: true) }

    /// The login shell's `PATH` from the last capture (`Exec`), so a launch
    /// can run tools before the shell answers again.
    public static var loginPATHFile: URL { support.appendingPathComponent("login-path.txt") }

    /// Unsaved editor text (`RecoveryStore`), a folder per project.
    public static var recoveryDirectory: URL { support.appendingPathComponent("recovery", isDirectory: true) }
}
