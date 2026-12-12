import Foundation

/// The most recently opened project folders, newest first, behind
/// File › Open Recent and the welcome window.
///
/// A value type so the ordering rules are unit-testable; the app's
/// `AppModel` owns one and saves it to `AppPaths.recentsFile` after each
/// change. It is our own list rather than `NSDocumentController`'s because
/// that only tracks documents; the app still notes each folder there so the
/// Dock menu shows recents too.
public struct RecentProjects: Codable, Equatable, Sendable {
    /// How many folders are remembered.
    public static let limit = 15

    /// Canonical folder paths, newest first, without duplicates.
    public private(set) var paths: [String]

    public init(paths: [String] = []) {
        self.paths = []
        for path in paths.reversed() { add(path) }
    }

    /// Moves `path` to the front, adding it if new, and trims to `limit`.
    public mutating func add(_ path: String) {
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        if paths.count > Self.limit { paths.removeLast(paths.count - Self.limit) }
    }

    /// Forgets `path`, for example after it turned out to be gone.
    public mutating func remove(_ path: String) {
        paths.removeAll { $0 == path }
    }

    /// Forgets every folder (File › Open Recent › Clear Menu).
    public mutating func clear() {
        paths.removeAll()
    }

    // MARK: Persistence

    /// Reads the list from `url`; a missing or unreadable file gives an empty list.
    public static func load(from url: URL) -> RecentProjects {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(RecentProjects.self, from: data)
        else { return RecentProjects() }
        return RecentProjects(paths: decoded.paths)
    }

    /// Writes the list to `url` atomically, creating its folder if needed.
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
