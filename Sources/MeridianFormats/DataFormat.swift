import Foundation
import MeridianCore

/// The structured formats Meridian checks and formats: JSON and YAML.
///
/// The app asks this, not the language name, whether a file gets live
/// validation, Format Document and Go to Key, so `.tfstate` files (JSON)
/// get them too.
public enum DataFormat: String, Sendable {
    case json
    case yaml

    /// The format of a file, from its name; nil for everything else.
    /// JSON with comments (`.jsonc`, `.json5`) is not strict JSON, so it
    /// is left out rather than flagged on every comment.
    public static func detect(fileName: String) -> DataFormat? {
        let lower = fileName.lowercased()
        if lower.hasSuffix(".tfstate") || lower.hasSuffix(".tfstate.backup") { return .json }
        switch (lower as NSString).pathExtension {
        case "json", "geojson", "har", "webmanifest": return .json
        case "yaml", "yml": return .yaml
        default: return nil
        }
    }

    /// The name shown in menus: "JSON", "YAML".
    public var displayName: String { rawValue.uppercased() }

    /// Checks `text`: its problems, and for YAML its documents.
    public func analyze(_ text: String) -> FormatAnalysis {
        switch self {
        case .json:
            FormatAnalysis(diagnostics: JSONParser.diagnostics(for: text), documents: [])
        case .yaml:
            YAMLValidator.analyze(text).formatAnalysis
        }
    }

    /// Every key and element of `text`, for Go to Key; empty when it
    /// doesn't parse.
    public func outline(_ text: String) -> [OutlineEntry] {
        switch self {
        case .json: JSONOutline.entries(for: text)
        case .yaml: YAMLOutline.entries(for: text)
        }
    }
}

/// What checking a file found, whatever its format.
public struct FormatAnalysis: Sendable {
    public var diagnostics: [Diagnostic]
    /// The YAML stream's documents (empty for JSON).
    public var documents: [YAMLDocumentInfo]

    public init(diagnostics: [Diagnostic], documents: [YAMLDocumentInfo]) {
        self.diagnostics = diagnostics
        self.documents = documents
    }

    public var hasErrors: Bool { diagnostics.contains { $0.severity == .error } }
}

extension YAMLAnalysis {
    var formatAnalysis: FormatAnalysis { FormatAnalysis(diagnostics: diagnostics, documents: documents) }
}
