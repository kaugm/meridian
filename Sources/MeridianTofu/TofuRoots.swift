import Foundation

/// A root module: a folder tofu is run in, with its own state, workspaces
/// and `.terraform` (Phase 10). Infrastructure repos often hold several
/// (`envs/prod`, `envs/staging`, `bootstrap`), next to child modules that
/// are only ever called by them.
public struct TofuRoot: Hashable, Sendable, Identifiable {
    /// Relative to the project folder; empty for the project folder itself.
    public let path: String
    public let url: URL

    public init(path: String, url: URL) {
        self.path = path
        self.url = url
    }

    public var id: String { path }

    /// How the pane names it: its relative path, or the project folder's
    /// name when it is the project folder.
    public var displayName: String {
        path.isEmpty ? url.lastPathComponent : path
    }
}

/// What a folder's `*.tf` and `*.tofu` files declare, as far as finding
/// roots and checking `tofu init` need: read line by line, not parsed as
/// HCL, which is enough for blocks that start a line as `tofu fmt` writes
/// them.
public struct TofuFolderScan: Equatable, Sendable {
    /// A `backend "…"` or `cloud { … }` block in `terraform { … }`.
    public var hasBackend = false
    /// A top-level `provider "…" { … }` block.
    public var hasProvider = false
    /// Names of the top-level `module "…"` calls.
    public var moduleCalls: [String] = []
    /// `source = "./…"` and `"../…"` of module calls: local child modules,
    /// resolved against the folder.
    public var localSources: [URL] = []
    /// Whether any configuration file was found at all.
    public var hasConfiguration = false

    public init() {}

    /// Files larger than this are skipped: generated, not hand-written.
    static let maximumFileSize = 2 << 20

    /// Reads the configuration files directly in `folder`.
    public static func scan(_ folder: URL) -> TofuFolderScan {
        var scan = TofuFolderScan()
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? []
        for file in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where TofuRootFinder.isConfiguration(file.lastPathComponent) {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, (values?.fileSize ?? 0) <= maximumFileSize,
                  let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            scan.hasConfiguration = true
            scan.read(text, in: folder)
        }
        return scan
    }

    /// Picks the declarations out of one file's text.
    mutating func read(_ text: String, in folder: URL) {
        var inModule = false
        var depth = 0
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.hasPrefix("//") { continue }
            if depth == 0 {
                if line.hasPrefix("provider ") || line.hasPrefix("provider\"") {
                    hasProvider = true
                } else if line.hasPrefix("module "), let name = Self.firstLabel(line) {
                    moduleCalls.append(name)
                    inModule = true
                }
            } else if depth == 1 {
                if line.hasPrefix("backend ") || line.hasPrefix("backend\"") || line.hasPrefix("cloud ")
                    || line.hasPrefix("cloud{") {
                    hasBackend = true
                } else if inModule, line.hasPrefix("source"), let value = Self.stringValue(line),
                          value.hasPrefix("./") || value.hasPrefix("../") {
                    localSources.append(folder.appendingPathComponent(value).standardizedFileURL)
                }
            }
            depth += Self.braceBalance(line)
            if depth <= 0 {
                depth = 0
                inModule = false
            }
        }
    }

    /// The first quoted label of a block header: `module "vpc" {` → `vpc`.
    static func firstLabel(_ line: String) -> String? {
        guard let open = line.firstIndex(of: "\"") else { return nil }
        let rest = line[line.index(after: open)...]
        guard let close = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<close])
    }

    /// The string of `key = "value"`.
    static func stringValue(_ line: String) -> String? {
        guard let equals = line.firstIndex(of: "=") else { return nil }
        return firstLabel(String(line[line.index(after: equals)...]))
    }

    /// Opening minus closing braces outside strings and trailing comments.
    static func braceBalance(_ line: String) -> Int {
        var balance = 0
        var inString = false
        var escaped = false
        var previous: Character = " "
        for character in line {
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else {
                switch character {
                case "\"": inString = true
                case "#": return balance
                case "/" where previous == "/": return balance
                case "{": balance += 1
                case "}": balance -= 1
                default: break
                }
            }
            previous = character
        }
        return balance
    }
}

/// Finds the root modules under a project folder (Phase 10).
///
/// A folder is a root when its configuration has a backend, a provider
/// block or module calls, or when it has been initialized (`.terraform`).
/// Child modules usually have none of these, but some call modules of
/// their own, so a folder that another folder calls as a local module
/// (`source = "./modules/net"`) is not a root unless it has a backend or
/// `.terraform`. Roots nested in other roots are all listed.
/// `.meridian.toml`'s `[tofu] roots` replaces the search entirely.
public enum TofuRootFinder {
    /// How deep below the project folder it looks.
    public static let maxDepth = 8
    /// Entries examined at most, so a huge non-infrastructure folder costs little.
    public static let entryLimit = 50_000

    private static let skipped: Set<String> = [".git", ".terraform", "node_modules", ".build", "vendor", ".venv"]

    /// Whether a file name is OpenTofu configuration.
    public static func isConfiguration(_ name: String) -> Bool {
        name.hasSuffix(".tf") || name.hasSuffix(".tofu")
    }

    /// The roots under `projectRoot`, sorted by path. `overrides` are
    /// paths relative to the project (`.` or empty for the project folder);
    /// those that aren't folders are left out. Call it off the main actor.
    public static func find(in projectRoot: URL, overrides: [String] = []) -> [TofuRoot] {
        let base = projectRoot.standardizedFileURL
        if !overrides.isEmpty {
            var seen = Set<String>()
            return overrides.compactMap { raw -> TofuRoot? in
                let path = normalize(raw)
                let url = path.isEmpty ? base : base.appendingPathComponent(path).standardizedFileURL
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
                      seen.insert(path).inserted else { return nil }
                return TofuRoot(path: path, url: url)
            }
        }

        var scans: [(url: URL, scan: TofuFolderScan, initialized: Bool)] = []
        var level = [base]
        var examined = 0
        let manager = FileManager.default
        walk: for _ in 0...maxDepth {
            var next: [URL] = []
            for folder in level {
                guard let entries = try? manager.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
                var hasConfiguration = false
                var initialized = false
                for entry in entries {
                    examined += 1
                    if examined > entryLimit { break walk }
                    let name = entry.lastPathComponent
                    let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    if isDirectory {
                        if name == ".terraform" { initialized = true }
                        if !skipped.contains(name) { next.append(entry) }
                    } else if isConfiguration(name) {
                        hasConfiguration = true
                    }
                }
                if hasConfiguration {
                    scans.append((folder.standardizedFileURL, TofuFolderScan.scan(folder), initialized))
                }
            }
            level = next
            if level.isEmpty { break }
        }

        let called = Set(scans.flatMap { $0.scan.localSources.map(\.path) })
        return scans.compactMap { entry -> TofuRoot? in
            let scan = entry.scan
            let declaresRoot = scan.hasBackend || scan.hasProvider || !scan.moduleCalls.isEmpty || entry.initialized
            guard declaresRoot else { return nil }
            if called.contains(entry.url.path), !scan.hasBackend, !entry.initialized { return nil }
            return TofuRoot(path: relativePath(of: entry.url, in: base), url: entry.url)
        }
        .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// `./envs/prod/` → `envs/prod`; `.` → empty.
    static func normalize(_ path: String) -> String {
        var parts = path.split(separator: "/").map(String.init).filter { $0 != "." && !$0.isEmpty }
        if parts.isEmpty { return "" }
        if parts.last == "" { parts.removeLast() }
        return parts.joined(separator: "/")
    }

    static func relativePath(of url: URL, in base: URL) -> String {
        let path = url.path
        let basePath = base.path
        guard path.hasPrefix(basePath) else { return path }
        return String(path.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
