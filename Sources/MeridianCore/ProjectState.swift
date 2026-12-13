import CryptoKit
import Foundation

/// What Meridian remembers about one project between launches: layout, the
/// chosen AWS profile, the tofu workspace being viewed, favorites and the
/// file tree's toggles. Later phases add open tabs (ARCHITECTURE §3,
/// Persistence).
///
/// It is per user and per machine, so it lives in Application Support, not
/// in the repo (that is `.meridian.toml`). Every field is optional in the
/// JSON so files written by older builds still load.
public struct ProjectState: Codable, Equatable, Sendable {
    /// The sidebar's modes (REQUIREMENTS, Window layout). Raw values are
    /// stored, so they must not change.
    public enum SidebarMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case files, git, tofu, aws
        public var id: String { rawValue }
    }

    /// Default and limits for the bottom panel's height, in points.
    public static let defaultPanelHeight: Double = 220
    public static let minPanelHeight: Double = 80
    /// Default sidebar width, in points.
    public static let defaultSidebarWidth: Double = 240

    /// The project folder this state belongs to, kept for debugging (the
    /// file name is only a hash).
    public var path: String
    public var sidebarMode: SidebarMode
    public var sidebarVisible: Bool
    public var sidebarWidth: Double
    public var bottomPanelVisible: Bool
    public var bottomPanelHeight: Double
    /// The profile picked for this project, overriding `.meridian.toml`'s default.
    public var awsProfile: String?
    /// The tofu workspace being viewed (`TF_WORKSPACE`), per ADR 0004.
    public var tofuWorkspace: String?
    /// Favorite files and folders (relative paths), in the user's order.
    public var favorites: [String]
    /// View › Show Hidden Files.
    public var showHidden: Bool
    /// View › Show Ignored Files.
    public var showIgnored: Bool

    public init(
        path: String,
        sidebarMode: SidebarMode = .files,
        sidebarVisible: Bool = true,
        sidebarWidth: Double = ProjectState.defaultSidebarWidth,
        bottomPanelVisible: Bool = false,
        bottomPanelHeight: Double = ProjectState.defaultPanelHeight,
        awsProfile: String? = nil,
        tofuWorkspace: String? = nil,
        favorites: [String] = [],
        showHidden: Bool = false,
        showIgnored: Bool = false
    ) {
        self.path = path
        self.sidebarMode = sidebarMode
        self.sidebarVisible = sidebarVisible
        self.sidebarWidth = sidebarWidth
        self.bottomPanelVisible = bottomPanelVisible
        self.bottomPanelHeight = bottomPanelHeight
        self.awsProfile = awsProfile
        self.tofuWorkspace = tofuWorkspace
        self.favorites = favorites
        self.showHidden = showHidden
        self.showIgnored = showIgnored
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ProjectState(path: try c.decodeIfPresent(String.self, forKey: .path) ?? "")
        path = defaults.path
        // An unknown mode (from a newer build) falls back rather than failing the whole file.
        sidebarMode = (try? c.decodeIfPresent(SidebarMode.self, forKey: .sidebarMode)) ?? defaults.sidebarMode
        sidebarVisible = try c.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? defaults.sidebarVisible
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? defaults.sidebarWidth
        bottomPanelVisible = try c.decodeIfPresent(Bool.self, forKey: .bottomPanelVisible) ?? defaults.bottomPanelVisible
        bottomPanelHeight = try c.decodeIfPresent(Double.self, forKey: .bottomPanelHeight) ?? defaults.bottomPanelHeight
        awsProfile = try c.decodeIfPresent(String.self, forKey: .awsProfile)
        tofuWorkspace = try c.decodeIfPresent(String.self, forKey: .tofuWorkspace)
        favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
        showHidden = try c.decodeIfPresent(Bool.self, forKey: .showHidden) ?? defaults.showHidden
        showIgnored = try c.decodeIfPresent(Bool.self, forKey: .showIgnored) ?? defaults.showIgnored
    }
}

/// Reads and writes `ProjectState` files in
/// `Application Support/Meridian/projects/<hash>.json`.
///
/// The file name is a hash of the canonical project path, so any folder
/// (however long, whatever characters) maps to one safe, stable name, and
/// two windows on the same folder share their state.
public struct ProjectStateStore: Sendable {
    /// The folder holding the state files.
    public let directory: URL

    public init(directory: URL = AppPaths.projectsDirectory) {
        self.directory = directory
    }

    /// The first 16 bytes of SHA-256 of the canonical path, as hex.
    public static func key(for path: String) -> String {
        let digest = SHA256.hash(data: Data(ProjectRef.canonicalPath(path).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Where the state for `path` is stored.
    public func url(for path: String) -> URL {
        directory.appendingPathComponent(Self.key(for: path) + ".json")
    }

    /// The saved state for `path`, or a fresh default one when there is none
    /// or it can't be read (state is a convenience; losing it is harmless).
    public func load(for path: String) -> ProjectState {
        let canonical = ProjectRef.canonicalPath(path)
        guard let data = try? Data(contentsOf: url(for: canonical)),
              var state = try? JSONDecoder().decode(ProjectState.self, from: data)
        else { return ProjectState(path: canonical) }
        state.path = canonical
        return state
    }

    /// Writes `state` atomically, creating the folder if needed.
    public func save(_ state: ProjectState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: url(for: state.path), options: .atomic)
    }
}
