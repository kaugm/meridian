import CryptoKit
import Foundation

/// What Meridian remembers about one project between launches: layout, the
/// chosen AWS profile, the tofu workspace being viewed, favorites and the
/// file tree's toggles, and the editor's open tabs (ARCHITECTURE §3,
/// Persistence).
///
/// It is per user and per machine, so it lives in Application Support, not
/// in the repo (that is `.meridian.toml`). Every field is optional in the
/// JSON so files written by older builds still load.
public struct ProjectState: Codable, Equatable, Sendable {
    /// The side pane's modes (REQUIREMENTS, Window layout). Raw values are
    /// stored, so they must not change. AWS had a mode until ADR 0017;
    /// state saved with it decodes as `files` (an unknown mode falls back).
    public enum SidebarMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case files, git, tofu
        public var id: String { rawValue }
    }

    /// Default and limits for the width of the side pane on the right,
    /// which holds the current mode's content (Files, Git, OpenTofu) over
    /// the terminal (ADR 0036).
    public static let defaultPaneWidth: Double = 360
    public static let minPaneWidth: Double = 220
    public static let maxPaneWidth: Double = 900
    /// Default and limits for the terminal's share of the side pane's
    /// height while the mode's content shows above it (ADR 0036).
    public static let defaultTerminalFraction: Double = 0.4
    public static let terminalFractionRange: ClosedRange<Double> = 0.15...0.85

    /// The project folder this state belongs to, kept for debugging (the
    /// file name is only a hash).
    public var path: String
    public var sidebarMode: SidebarMode
    /// Whether the side pane shows the mode's content, at its top.
    public var sidebarVisible: Bool
    /// Whether the side pane shows the terminal, under the mode's content
    /// or, with that hidden, filling the pane (ADR 0036).
    public var terminalVisible: Bool
    /// The side pane's width; it shows when either is visible.
    public var paneWidth: Double
    /// The terminal's share of the pane's height while both show.
    public var terminalFraction: Double
    /// The profile picked for this project, overriding `.meridian.toml`'s default.
    public var awsProfile: String?
    /// The tofu workspace viewed in each root module (`TF_WORKSPACE`, ADR
    /// 0004), keyed by the root's path relative to the project ("" for the
    /// project folder). Builds before Phase 10 kept one `tofuWorkspace`
    /// for the whole window; it is no longer read, since it named no root.
    public var tofuWorkspaces: [String: String]
    /// The root module the OpenTofu pane shows, by the same relative path.
    public var tofuRoot: String?
    /// Favorite files and folders (relative paths), in the user's order.
    public var favorites: [String]
    /// View › Show Ignored Files.
    public var showIgnored: Bool
    /// The editor's tabs, in order (paths relative to the project, absolute
    /// outside it), so they reopen on the next launch.
    public var openFiles: [String]
    /// The frontmost tab's path, one of `openFiles`.
    public var selectedFile: String?

    public init(
        path: String,
        sidebarMode: SidebarMode = .files,
        sidebarVisible: Bool = true,
        terminalVisible: Bool = false,
        paneWidth: Double = ProjectState.defaultPaneWidth,
        terminalFraction: Double = ProjectState.defaultTerminalFraction,
        awsProfile: String? = nil,
        tofuWorkspaces: [String: String] = [:],
        tofuRoot: String? = nil,
        favorites: [String] = [],
        showIgnored: Bool = false,
        openFiles: [String] = [],
        selectedFile: String? = nil
    ) {
        self.path = path
        self.sidebarMode = sidebarMode
        self.sidebarVisible = sidebarVisible
        self.terminalVisible = terminalVisible
        self.paneWidth = paneWidth
        self.terminalFraction = terminalFraction
        self.awsProfile = awsProfile
        self.tofuWorkspaces = tofuWorkspaces
        self.tofuRoot = tofuRoot
        self.favorites = favorites
        self.showIgnored = showIgnored
        self.openFiles = openFiles
        self.selectedFile = selectedFile
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ProjectState(path: try c.decodeIfPresent(String.self, forKey: .path) ?? "")
        path = defaults.path
        // An unknown mode (from a newer build) falls back rather than failing the whole file.
        sidebarMode = (try? c.decodeIfPresent(SidebarMode.self, forKey: .sidebarMode)) ?? defaults.sidebarMode
        sidebarVisible = try c.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? defaults.sidebarVisible
        // Builds before the terminal moved to the right kept it in a bottom
        // panel; whether it showed still applies, its height does not.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        terminalVisible = try c.decodeIfPresent(Bool.self, forKey: .terminalVisible)
            ?? legacy.decodeIfPresent(Bool.self, forKey: .bottomPanelVisible)
            ?? defaults.terminalVisible
        // Builds before the single side pane had a sidebar on the left and
        // a terminal on the right; the terminal's width suits the new pane.
        paneWidth = try c.decodeIfPresent(Double.self, forKey: .paneWidth)
            ?? legacy.decodeIfPresent(Double.self, forKey: .terminalWidth)
            ?? defaults.paneWidth
        // Builds between ADR 0007 and ADR 0036 showed one or the other and
        // never saved a fraction; builds before them saved one with the
        // same meaning.
        let fraction = try c.decodeIfPresent(Double.self, forKey: .terminalFraction) ?? defaults.terminalFraction
        terminalFraction = min(max(fraction, Self.terminalFractionRange.lowerBound),
                               Self.terminalFractionRange.upperBound)
        awsProfile = try c.decodeIfPresent(String.self, forKey: .awsProfile)
        tofuWorkspaces = try c.decodeIfPresent([String: String].self, forKey: .tofuWorkspaces) ?? [:]
        tofuRoot = try c.decodeIfPresent(String.self, forKey: .tofuRoot)
        favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
        showIgnored = try c.decodeIfPresent(Bool.self, forKey: .showIgnored) ?? defaults.showIgnored
        openFiles = try c.decodeIfPresent([String].self, forKey: .openFiles) ?? []
        selectedFile = try c.decodeIfPresent(String.self, forKey: .selectedFile)
    }

    /// Keys only older files have.
    private enum LegacyKeys: String, CodingKey {
        case bottomPanelVisible
        case terminalWidth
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
