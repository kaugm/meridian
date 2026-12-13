import Foundation
import os
import SwiftTreeSitter
import TreeSitterBash
import TreeSitterDockerfile
import TreeSitterHCL
import TreeSitterJSON
import TreeSitterMarkdown
import TreeSitterTOML
import TreeSitterYAML

/// The languages Meridian highlights (ADR 0003): the formats of an
/// infrastructure repository. Each one is a tree-sitter grammar plus our
/// own highlight query (`HighlightQueries`).
///
/// Grammars and queries load on first use, so a project that never opens
/// a TOML file never compiles the TOML query.
public enum SyntaxLanguage: String, CaseIterable, Sendable {
    case json
    case yaml
    case hcl
    case bash
    case markdown
    case dockerfile
    case toml

    private static let log = Logger(subsystem: "dev.meridian.app", category: "syntax")

    // MARK: Detection

    /// The language for a file, from its name, or for a file without a
    /// telling name, from a `#!` first line. Nil means plain text.
    public static func detect(fileName: String, firstLine: String? = nil) -> SyntaxLanguage? {
        let lower = fileName.lowercased()
        if lower == "dockerfile" || lower.hasPrefix("dockerfile.") || lower.hasSuffix(".dockerfile")
            || lower == "containerfile" {
            return .dockerfile
        }
        if [".bashrc", ".bash_profile", ".zshrc", ".zprofile", ".profile", ".envrc", ".env"].contains(lower)
            || lower.hasPrefix(".env.") {
            return .bash
        }
        switch (lower as NSString).pathExtension {
        case "json", "jsonc", "tfstate": return .json
        case "yaml", "yml": return .yaml
        case "tf", "tofu", "tfvars", "hcl": return .hcl
        case "sh", "bash", "zsh": return .bash
        case "md", "markdown": return .markdown
        case "toml": return .toml
        default: break
        }
        if let firstLine, firstLine.hasPrefix("#!"),
           firstLine.range(of: #"\b(ba|z|k|da)?sh\b"#, options: .regularExpression) != nil {
            return .bash
        }
        return nil
    }

    // MARK: Grammar and query

    /// The tree-sitter grammar.
    public var grammar: SwiftTreeSitter.Language {
        switch self {
        case .json: Language(tree_sitter_json())
        case .yaml: Language(tree_sitter_yaml())
        case .hcl: Language(tree_sitter_hcl())
        case .bash: Language(tree_sitter_bash())
        case .markdown: Language(tree_sitter_markdown())
        case .dockerfile: Language(tree_sitter_dockerfile())
        case .toml: Language(tree_sitter_toml())
        }
    }

    /// The compiled highlight query; nil only if it fails to compile, which
    /// the tests rule out.
    public var highlightsQuery: Query? {
        switch self {
        case .json: Self.jsonQuery
        case .yaml: Self.yamlQuery
        case .hcl: Self.hclQuery
        case .bash: Self.bashQuery
        case .markdown: Self.markdownQuery
        case .dockerfile: Self.dockerfileQuery
        case .toml: Self.tomlQuery
        }
    }

    // Static lets compile each query once, on first use, thread-safely.
    private static let jsonQuery = compile(.json)
    private static let yamlQuery = compile(.yaml)
    private static let hclQuery = compile(.hcl)
    private static let bashQuery = compile(.bash)
    private static let markdownQuery = compile(.markdown)
    private static let dockerfileQuery = compile(.dockerfile)
    private static let tomlQuery = compile(.toml)

    /// Compiles a language's query, throwing the grammar's complaint (the
    /// tests call this to check every query against its grammar).
    static func compileQuery(_ language: SyntaxLanguage) throws -> Query {
        try Query(language: language.grammar, data: Data(HighlightQueries.source(for: language).utf8))
    }

    private static func compile(_ language: SyntaxLanguage) -> Query? {
        do {
            return try compileQuery(language)
        } catch {
            log.error("Highlight query for \(language.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
