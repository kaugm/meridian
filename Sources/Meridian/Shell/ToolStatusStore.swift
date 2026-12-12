import MeridianCore
import Observation

/// Whether git, tofu and aws can be found, and which versions they are,
/// for the sidebar's tool-missing empty states and Settings › Tools.
///
/// App-wide, because the search path and overrides are. Lookups are cheap
/// (`Exec.locate` only checks the file system), but version checks start a
/// process, so they run only when asked.
@MainActor
@Observable
final class ToolStatusStore {
    /// What is known about one tool.
    enum Status: Equatable {
        /// Not looked up yet (or invalidated since).
        case unknown
        case found(path: String)
        case missing
    }

    private(set) var statuses: [String: Status] = [:]
    /// The result of the last version check per tool.
    private(set) var versions: [String: Result<String, ExecError>] = [:]
    /// Tools whose version check is running.
    private(set) var checking: Set<String> = []
    /// The directories searched, highest priority first.
    private(set) var searchPath: [String] = []

    /// The cached status of `tool`.
    func status(of tool: Tool) -> Status {
        statuses[tool.name] ?? .unknown
    }

    /// Looks `tool` up unless it already has been.
    func check(_ tool: Tool) async {
        guard status(of: tool) == .unknown else { return }
        await refresh(tool)
    }

    /// Looks `tool` up again.
    func refresh(_ tool: Tool) async {
        let path = await Exec.shared.locate(tool.name)
        statuses[tool.name] = path.map { .found(path: $0) } ?? .missing
        searchPath = await Exec.shared.searchPath()
    }

    /// Runs the tool's version command through `Exec` (Settings › Tools).
    func checkVersion(_ tool: Tool) async {
        checking.insert(tool.name)
        defer { checking.remove(tool.name) }
        do {
            let result = try await Exec.shared.run(tool.name, tool.versionArguments, options: ExecOptions(timeout: .seconds(20)))
            let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            versions[tool.name] = .success(output.split(separator: "\n").first.map(String.init) ?? output)
        } catch {
            versions[tool.name] = .failure(error)
        }
        await refresh(tool)
    }

    /// Forgets every lookup after the search path or an override changed,
    /// then looks up again the tools that had been looked up.
    func invalidate() async {
        let known = Tool.all.filter { status(of: $0) != .unknown }
        statuses.removeAll()
        versions.removeAll()
        for tool in known { await refresh(tool) }
    }
}
