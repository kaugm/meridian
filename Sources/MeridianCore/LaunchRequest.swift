import Foundation

/// A request to open a project folder, however it reached the app.
///
/// `mrd` encodes it as a `meridian://open?…` URL and hands that to
/// `open -b dev.meridian.app`. A URL (unlike `open --args`) is delivered as an
/// Apple event to a running app too, so it carries `--new-window` and the
/// caller's `PATH` whether or not Meridian is already open. The same type
/// also decodes file URLs (Dock drops, Finder "Open With") and `--project`
/// launch arguments (running the binary directly), so the app has a single
/// entry point for all of them.
public struct LaunchRequest: Equatable, Sendable {
    /// The URL scheme registered in `Info.plist` by `build-app.sh`.
    public static let scheme = "meridian"

    /// The absolute path of the folder to open (canonicalized by `ProjectRef`).
    public var path: String
    /// Open another window even if the folder is already open.
    public var newWindow: Bool
    /// The caller's `PATH`, merged into the tool search path by `Exec` (Phase 01).
    public var callerPATH: String?
    /// Names (never values) of `AWS_*` variables set in the caller's shell,
    /// so the app can warn that credentials in the environment would
    /// override the chosen profile (ADR 0004).
    public var awsVariableNames: [String]

    public init(path: String, newWindow: Bool = false, callerPATH: String? = nil, awsVariableNames: [String] = []) {
        self.path = path
        self.newWindow = newWindow
        self.callerPATH = callerPATH
        self.awsVariableNames = awsVariableNames
    }

    // MARK: URL form

    /// The `meridian://open?path=…` URL that `mrd` sends to the app.
    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "open"
        var items = [URLQueryItem(name: "path", value: path)]
        if newWindow { items.append(URLQueryItem(name: "new-window", value: "1")) }
        if let callerPATH { items.append(URLQueryItem(name: "env-path", value: callerPATH)) }
        if !awsVariableNames.isEmpty {
            items.append(URLQueryItem(name: "aws-vars", value: awsVariableNames.joined(separator: ",")))
        }
        components.queryItems = items
        return components.url!
    }

    /// Decodes a `meridian://open` URL or a file URL; returns nil for anything else.
    public init?(url: URL) {
        if url.isFileURL {
            self.init(path: url.path)
            return
        }
        guard url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let path = items.first(where: { $0.name == "path" })?.value, !path.isEmpty
        else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        self.init(
            path: path,
            newWindow: value("new-window") == "1",
            callerPATH: value("env-path"),
            awsVariableNames: value("aws-vars").map { $0.split(separator: ",").map(String.init) } ?? []
        )
    }

    // MARK: Launch arguments

    /// Decodes `--project <path> [--new-window]` from the app's own launch
    /// arguments; returns nil when there is no `--project`. Unknown arguments
    /// (such as the `-NSDocumentRevisionsDebugMode` pairs Xcode-style launches
    /// add) are ignored.
    public init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--project"),
              arguments.indices.contains(index + 1)
        else { return nil }
        self.init(path: arguments[index + 1], newWindow: arguments.contains("--new-window"))
    }
}
