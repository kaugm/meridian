import Foundation

/// One named AWS profile, as the AWS CLI and SDKs see it: what the window's
/// profile switcher lists and sets as `AWS_PROFILE` (ADR 0004).
public struct AWSProfile: Equatable, Hashable, Sendable, Identifiable {
    /// The name passed as `AWS_PROFILE`; `default` for `[default]`.
    public var name: String
    /// The profile's `region` in the config file, shown beside its name.
    public var region: String?

    public var id: String { name }

    public init(name: String, region: String? = nil) {
        self.name = name
        self.region = region
    }
}

/// Reads the profile names in `~/.aws/config` and `~/.aws/credentials`
/// (or wherever `AWS_CONFIG_FILE` and `AWS_SHARED_CREDENTIALS_FILE` point),
/// so the OpenTofu pane can offer them.
///
/// Only section headers are taken from the credentials file, and only
/// `region` from the config file: secret values are never read into the
/// app's own values (REQUIREMENTS, AWS). Meridian never writes either file.
public enum AWSProfiles {
    /// The profile the AWS CLI uses when `AWS_PROFILE` isn't set.
    public static let defaultName = "default"

    // MARK: Loading

    /// The profiles in the files `environment` points to, falling back to
    /// `~/.aws` under `home`. A missing or unreadable file adds nothing.
    public static func load(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AWSProfile] {
        let config = path(environment["AWS_CONFIG_FILE"], default: home.appending(path: ".aws/config"))
        let credentials = path(environment["AWS_SHARED_CREDENTIALS_FILE"],
                               default: home.appending(path: ".aws/credentials"))
        return parse(config: read(config), credentials: read(credentials))
    }

    private static func path(_ override: String?, default fallback: URL) -> URL {
        guard let override, !override.isEmpty else { return fallback }
        return URL(filePath: (override as NSString).expandingTildeInPath)
    }

    private static func read(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    // MARK: Parsing

    /// The profiles in a config file's text and a credentials file's text:
    /// `[default]` and `[profile name]` in the config (other sections such
    /// as `[sso-session x]` are not profiles), every `[name]` in the
    /// credentials. Sorted by name with `default` first, each once.
    public static func parse(config: String, credentials: String) -> [AWSProfile] {
        var regions: [String: String?] = [:]

        var current: String?
        for line in lines(config) {
            if let section = sectionName(line) {
                current = configProfileName(section)
                if let current, regions[current] == nil { regions[current] = .some(nil) }
            } else if let current, let (key, value) = keyValue(line), key == "region", !value.isEmpty {
                regions[current] = value
            }
        }
        for line in lines(credentials) {
            if let section = sectionName(line), !section.isEmpty, regions[section] == nil {
                regions[section] = .some(nil)
            }
        }

        return regions
            .map { AWSProfile(name: $0.key, region: $0.value) }
            .sorted { a, b in
                if (a.name == defaultName) != (b.name == defaultName) { return a.name == defaultName }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    /// Lines without comments (`#` or `;` at the start) or blank ones.
    private static func lines(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces)[...] }
            .filter { !$0.isEmpty && $0.first != "#" && $0.first != ";" }
    }

    /// `[ profile  dev ]` → `profile  dev`, trimmed; nil for other lines.
    private static func sectionName(_ line: Substring) -> String? {
        guard line.first == "[", let close = line.lastIndex(of: "]") else { return nil }
        return line[line.index(after: line.startIndex)..<close].trimmingCharacters(in: .whitespaces)
    }

    /// The profile a config file section declares: `default` and
    /// `profile x` do, anything else (`sso-session x`, `services x`) doesn't.
    private static func configProfileName(_ section: String) -> String? {
        if section == defaultName { return defaultName }
        let parts = section.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0] == "profile" else { return nil }
        let name = parts[1].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// `key = value`, both trimmed; the value up to an inline comment.
    private static func keyValue(_ line: Substring) -> (String, String)? {
        guard let equals = line.firstIndex(of: "=") else { return nil }
        let key = line[..<equals].trimmingCharacters(in: .whitespaces)
        var value = line[line.index(after: equals)...]
        if let comment = value.firstIndex(where: { $0 == "#" || $0 == ";" }) { value = value[..<comment] }
        return (key, value.trimmingCharacters(in: .whitespaces))
    }
}
