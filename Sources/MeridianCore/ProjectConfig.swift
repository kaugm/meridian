import Foundation
import TOMLDecoder

/// A project's optional, committable `.meridian.toml`: settings a team
/// shares for one repo (REQUIREMENTS, Platform and build). Meridian only
/// reads it; per-user choices go to `ProjectState` instead.
///
/// Schema v1:
///
/// ```toml
/// version = 1                     # optional
///
/// [aws]
/// profile = "prod-admin"          # default profile for this project
///
/// [tofu]
/// roots = ["envs/prod", "envs/staging"]   # root modules, relative to the repo
///
/// [files]
/// exclude = ["node_modules", ".terraform"] # hidden from the file tree
/// ```
///
/// A broken file must never stop the window from working, so loading
/// returns problems (with line numbers) for a banner rather than throwing.
public struct ProjectConfig: Equatable, Sendable {
    /// The file name looked for at the project root.
    public static let fileName = ".meridian.toml"
    /// The newest schema version this build understands.
    public static let currentVersion = 1

    /// `[aws] profile`: the profile a window starts with when the user has
    /// not picked one for this project yet.
    public var awsProfile: String?
    /// `[tofu] roots`: root module folders relative to the project, overriding
    /// detection (Phase 10).
    public var tofuRoots: [String]
    /// `[files] exclude`: names or globs hidden from the file tree (Phase 02).
    public var filesExclude: [String]

    public init(awsProfile: String? = nil, tofuRoots: [String] = [], filesExclude: [String] = []) {
        self.awsProfile = awsProfile
        self.tofuRoots = tofuRoots
        self.filesExclude = filesExclude
    }

    /// The empty configuration, used when there is no file or it is broken.
    public static let empty = ProjectConfig()

    // MARK: Problems

    /// Something wrong with the file, shown in the window's banner.
    public struct Problem: Equatable, Sendable {
        /// Whether the file could be used at all.
        public enum Severity: Sendable {
            /// The file was not applied (syntax or type error).
            case error
            /// The file was applied, but part of it was ignored (unknown key).
            case warning
        }

        public let severity: Severity
        /// 1-based line, when known.
        public let line: Int?
        /// What is wrong, without the line prefix.
        public let message: String

        public init(severity: Severity, line: Int?, message: String) {
            self.severity = severity
            self.line = line
            self.message = message
        }

        /// "Line 3: …" or just the message.
        public var description: String {
            line.map { "Line \($0): \(message)" } ?? message
        }
    }

    /// The result of reading the file.
    public struct Loaded: Equatable, Sendable {
        /// The configuration to use: `.empty` when the file had an error.
        public let config: ProjectConfig
        /// Problems found, errors first. Empty for a clean (or absent) file.
        public let problems: [Problem]
        /// Whether a file was found at all.
        public let exists: Bool
    }

    // MARK: Loading

    /// Reads `.meridian.toml` from `projectRoot`. A missing file is not a
    /// problem; an unreadable one is.
    public static func load(projectRoot: URL) -> Loaded {
        let url = projectRoot.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return Loaded(config: .empty, problems: [], exists: false)
        }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let (config, problems) = parse(text)
            return Loaded(config: config, problems: problems, exists: true)
        } catch {
            let problem = Problem(severity: .error, line: nil, message: "Could not read the file: \(error.localizedDescription)")
            return Loaded(config: .empty, problems: [problem], exists: true)
        }
    }

    /// Parses TOML text against schema v1. On an error the config is
    /// `.empty`; unknown tables and keys only add warnings.
    public static func parse(_ text: String) -> (ProjectConfig, [Problem]) {
        let file: File
        do {
            file = try TOMLDecoder().decode(File.self, from: text)
        } catch {
            return (.empty, [problem(from: error)])
        }

        if let version = file.version, version > currentVersion || version < 1 {
            let line = lineNumber(ofKey: "version", in: text)
            let message = version > currentVersion
                ? "Schema version \(version) needs a newer Meridian (this one reads version \(currentVersion))."
                : "Schema version must be 1."
            return (.empty, [Problem(severity: .error, line: line, message: message)])
        }

        let config = ProjectConfig(
            awsProfile: file.aws?.profile.flatMap { $0.isEmpty ? nil : $0 },
            tofuRoots: file.tofu?.roots ?? [],
            filesExclude: file.files?.exclude ?? []
        )
        return (config, unknownKeyWarnings(file, in: text))
    }

    // MARK: Errors

    /// Turns a TOMLDecoder error into a problem. The decoder reports the line
    /// only in its message ("(Line 3) Syntax error…"), sometimes wrapped in a
    /// `DecodingError`, so the number is read back out of the text.
    static func problem(from error: any Error) -> Problem {
        var underlying: any Error = error
        if case DecodingError.dataCorrupted(let context) = error, let inner = context.underlyingError {
            underlying = inner
        }
        var message = String(describing: underlying)
        var line: Int?
        if let match = message.firstMatch(of: /^\(Line (\d+)\)\s*/) {
            line = Int(match.1)
            message.removeSubrange(match.range)
        } else if let decoding = underlying as? DecodingError {
            message = describe(decoding)
        }
        return Problem(severity: .error, line: line, message: message)
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context),
             .keyNotFound(_, let context), .dataCorrupted(let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
        @unknown default:
            return String(describing: error)
        }
    }

    // MARK: Unknown keys

    private static let knownKeys: [String: Set<String>] = [
        "": ["version", "aws", "tofu", "files"],
        "aws": ["profile"],
        "tofu": ["roots"],
        "files": ["exclude"],
    ]

    /// One warning per key the schema doesn't define, usually a typo
    /// (`profle`), which would otherwise be silently ignored.
    private static func unknownKeyWarnings(_ file: File, in text: String) -> [Problem] {
        var problems: [Problem] = []
        for key in file.unknownKeys {
            problems.append(Problem(
                severity: .warning,
                line: lineNumber(ofKey: key, in: text) ?? lineNumber(ofTable: key, in: text),
                message: "Unknown key “\(key)” is ignored."
            ))
        }
        for (table, keys) in [("aws", file.aws?.unknownKeys), ("tofu", file.tofu?.unknownKeys), ("files", file.files?.unknownKeys)] {
            for key in keys ?? [] {
                problems.append(Problem(
                    severity: .warning,
                    line: lineNumber(ofKey: key, inTable: table, in: text),
                    message: "Unknown key “\(key)” in [\(table)] is ignored."
                ))
            }
        }
        return problems
    }

    /// The first line that assigns `key` at the top level (before any table).
    static func lineNumber(ofKey key: String, in text: String) -> Int? {
        lineNumber(ofKey: key, inTable: nil, in: text)
    }

    /// The first line assigning `key` inside `[table]` (or before any table
    /// when `table` is nil). Good enough for pointing at a typo; exotic
    /// layouts (dotted keys, inline tables) just get no line.
    static func lineNumber(ofKey key: String, inTable table: String?, in text: String) -> Int? {
        var current: String?
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                current = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t"))
                continue
            }
            guard current == table else { continue }
            let name = line.split(separator: "=", maxSplits: 1).first?
                .trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            if name == key { return index + 1 }
        }
        return nil
    }

    /// The line of the `[table]` header.
    static func lineNumber(ofTable table: String, in text: String) -> Int? {
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("[") else { continue }
            if line.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t")) == table { return index + 1 }
        }
        return nil
    }
}

// MARK: - File schema

extension ProjectConfig {
    /// The file as decoded, before defaults; each level remembers the keys it
    /// did not recognize.
    struct File: Decodable {
        var version: Int?
        var aws: AWS?
        var tofu: Tofu?
        var files: Files?
        var unknownKeys: [String] = []

        struct AWS: Decodable {
            var profile: String?
            var unknownKeys: [String] = []
        }

        struct Tofu: Decodable {
            var roots: [String]?
            var unknownKeys: [String] = []
        }

        struct Files: Decodable {
            var exclude: [String]?
            var unknownKeys: [String] = []
        }
    }

    /// A coding key for any name, so `allKeys` reveals unknown keys.
    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
        init(_ name: String) { stringValue = name }
    }
}

extension ProjectConfig.File {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: ProjectConfig.AnyKey.self)
        version = try c.decodeIfPresent(Int.self, forKey: .init("version"))
        aws = try c.decodeIfPresent(AWS.self, forKey: .init("aws"))
        tofu = try c.decodeIfPresent(Tofu.self, forKey: .init("tofu"))
        files = try c.decodeIfPresent(Files.self, forKey: .init("files"))
        unknownKeys = ProjectConfig.unknown(c.allKeys, table: "")
    }
}

extension ProjectConfig.File.AWS {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: ProjectConfig.AnyKey.self)
        profile = try c.decodeIfPresent(String.self, forKey: .init("profile"))
        unknownKeys = ProjectConfig.unknown(c.allKeys, table: "aws")
    }
}

extension ProjectConfig.File.Tofu {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: ProjectConfig.AnyKey.self)
        roots = try c.decodeIfPresent([String].self, forKey: .init("roots"))
        unknownKeys = ProjectConfig.unknown(c.allKeys, table: "tofu")
    }
}

extension ProjectConfig.File.Files {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: ProjectConfig.AnyKey.self)
        exclude = try c.decodeIfPresent([String].self, forKey: .init("exclude"))
        unknownKeys = ProjectConfig.unknown(c.allKeys, table: "files")
    }
}

extension ProjectConfig {
    /// The keys in `keys` that `table` does not define, sorted for stable output.
    fileprivate static func unknown(_ keys: [AnyKey], table: String) -> [String] {
        let known = knownKeys[table] ?? []
        return keys.map(\.stringValue).filter { !known.contains($0) }.sorted()
    }
}
