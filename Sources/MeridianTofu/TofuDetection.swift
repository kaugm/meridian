import Foundation

/// Whether a project holds OpenTofu configuration at all, so the status
/// bar shows its Tofu item only where it means something (ADR 0015).
///
/// This is the cheap check the status bar needs before Phase 10's root
/// detection exists: any `*.tf` or `*.tofu` file within a few levels of
/// the project folder. It skips the folders that are never configuration
/// (`.terraform` module caches, `.git`, `node_modules`) and gives up after
/// `entryLimit` entries, so opening a huge folder that isn't an
/// infrastructure repo costs a moment at most.
public enum TofuDetection {
    /// Whether a change in `folder` (relative to `project`) can change
    /// which roots there are, or a root's workspace or init state: the
    /// folder holds OpenTofu files or `.terraform`, is a known root, lies
    /// in `.terraform`, or a known root under it is gone. The window uses
    /// it to skip walking the project for unrelated edits (Phase 13).
    public static func mayAffectRoots(_ folder: String, project: URL, knownRoots: [String]) -> Bool {
        if folder.split(separator: "/").contains(".terraform") { return true }
        if knownRoots.contains(folder) { return true }
        // A root under the folder was moved or deleted.
        let manager = FileManager.default
        if knownRoots.contains(where: { root in
            (folder.isEmpty || root.hasPrefix(folder + "/"))
                && !manager.fileExists(atPath: project.appending(path: root).path)
        }) { return true }
        let names = (try? manager.contentsOfDirectory(atPath: project.appending(path: folder).path)) ?? []
        return names.contains { name in
            name.hasSuffix(".tf") || name.hasSuffix(".tofu") || name.hasSuffix(".tf.json") || name == ".terraform"
                || name == ".terraform.lock.hcl"
        }
    }

    /// How deep below the project folder it looks.
    public static let maxDepth = 4
    /// Entries examined at most before it answers "no".
    public static let entryLimit = 20_000

    private static let extensions: Set<String> = ["tf", "tofu"]
    private static let skipped: Set<String> = [".git", ".terraform", "node_modules", ".build", "vendor"]

    /// Walks `root` breadth first, so a configuration near the top is
    /// found quickly. Call it off the main actor.
    public static func containsConfiguration(in root: URL) -> Bool {
        let manager = FileManager.default
        var level = [root]
        var examined = 0
        for _ in 0...maxDepth {
            var next: [URL] = []
            for folder in level {
                guard let entries = try? manager.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { continue }
                for entry in entries {
                    examined += 1
                    if examined > entryLimit { return false }
                    let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    if isDirectory {
                        if !skipped.contains(entry.lastPathComponent) { next.append(entry) }
                    } else if extensions.contains(entry.pathExtension) {
                        return true
                    }
                }
            }
            level = next
            if level.isEmpty { break }
        }
        return false
    }
}
