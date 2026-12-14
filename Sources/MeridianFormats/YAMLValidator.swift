import Foundation
import MeridianCore
import Yams

/// One document of a YAML stream, for the Kubernetes document list.
public struct YAMLDocumentInfo: Hashable, Sendable {
    /// 0-based position in the stream.
    public let index: Int
    /// The 1-based line its content starts on.
    public let line: Int
    /// `kind` and `metadata.name` when it has them (a Kubernetes object).
    public let kind: String?
    public let name: String?

    /// "Deployment/api", "Deployment", or "Document 3".
    public var title: String {
        switch (kind, name) {
        case (let kind?, let name?): "\(kind)/\(name)"
        case (let kind?, nil): kind
        default: "Document \(index + 1)"
        }
    }
}

/// What checking a YAML file found: its problems, and the documents that
/// parsed before the first error.
public struct YAMLAnalysis: Sendable {
    public var diagnostics: [Diagnostic]
    public var documents: [YAMLDocumentInfo]
}

/// YAML validation through Yams (libyaml, ADR 0003).
///
/// libyaml stops at the first syntax error, so a file shows at most one,
/// with its exact line and column; Yams adds duplicate keys, which YAML
/// forbids and Kubernetes silently resolves to the last one. Each document
/// of a multi-document stream (`---`) is checked in turn. Messages are
/// libyaml's, capitalized, with where the construct began ("while scanning
/// a quoted scalar from line 3"), and tab indentation gets a sentence of
/// its own since libyaml's ("found character that cannot start any
/// token") doesn't say what is wrong.
///
/// Yams values aren't `Sendable`; everything here runs on one task and
/// returns value types.
public enum YAMLValidator {
    public static func analyze(_ text: String) -> YAMLAnalysis {
        let lines = LineTable(text)
        var documents: [YAMLDocumentInfo] = []
        var diagnostics: [Diagnostic] = []
        do {
            let parser = try Parser(yaml: text)
            while let root = try parser.nextRoot() {
                documents.append(info(for: root, index: documents.count))
            }
        } catch let error as YamlError {
            diagnostics = self.diagnostics(for: error, lines: lines)
        } catch {
            diagnostics = [Diagnostic(severity: .error, message: error.localizedDescription, line: 1, column: 1,
                                      source: "YAML")]
        }
        return YAMLAnalysis(diagnostics: Diagnostic.ordered(diagnostics), documents: documents)
    }

    /// Parses every document, or throws the first error.
    static func compose(_ text: String) throws -> [Node] {
        let parser = try Parser(yaml: text)
        var roots: [Node] = []
        while let root = try parser.nextRoot() { roots.append(root) }
        return roots
    }

    private static func info(for root: Node, index: Int) -> YAMLDocumentInfo {
        let kind = root["kind"]?.string
        let name = root["metadata"]?["name"]?.string
        return YAMLDocumentInfo(index: index, line: root.mark?.line ?? 1, kind: kind, name: name)
    }

    // MARK: Errors

    private static func diagnostics(for error: YamlError, lines: LineTable) -> [Diagnostic] {
        func diagnostic(_ problem: String, _ mark: Mark, context: YamlError.Context?) -> Diagnostic {
            let line = min(max(mark.line, 1), lines.count)
            let column = lines.utf16Column(line: line, scalarColumn: mark.column)
            if isTabProblem(problem, line: line, lines: lines) {
                return Diagnostic(severity: .error, message: "Tabs can't be used for indentation in YAML",
                                  line: line, column: 1, length: lines.leadingWhitespace(line: line), source: "YAML")
            }
            var message = capitalized(problem)
            if let context, context.mark.line != mark.line || context.mark.column != mark.column {
                message += " (\(context.text) from line \(context.mark.line))"
            }
            return Diagnostic(severity: .error, message: message, line: line, column: column, length: 1, source: "YAML")
        }

        switch error {
        case .scanner(let context, let problem, let mark, _),
             .parser(let context, let problem, let mark, _),
             .composer(let context, let problem, let mark, _):
            return [diagnostic(problem, mark, context: context)]
        case .duplicatedKeysInMapping(let duplicates, _):
            return duplicates.values.flatMap { nodes in
                // The first occurrence is fine; each later one is the error.
                let sorted = nodes.compactMap { node in node.mark.map { (node, $0) } }
                    .sorted { ($0.1.line, $0.1.column) < ($1.1.line, $1.1.column) }
                return sorted.dropFirst().map { node, mark in
                    let key = node.string ?? "?"
                    return Diagnostic(severity: .error, message: "Duplicate key \"\(key)\"", line: mark.line,
                                      column: lines.utf16Column(line: mark.line, scalarColumn: mark.column),
                                      length: key.utf16.count, source: "YAML")
                }
            }
        case .reader(let problem, _, _, _):
            return [Diagnostic(severity: .error, message: capitalized(problem), line: 1, column: 1, source: "YAML")]
        default:
            return [Diagnostic(severity: .error, message: "\(error)", line: 1, column: 1, source: "YAML")]
        }
    }

    /// libyaml's complaint about a tab where indentation was expected.
    private static func isTabProblem(_ problem: String, line: Int, lines: LineTable) -> Bool {
        (problem.contains("cannot start any token") || problem.contains("tab character"))
            && lines.indentationHasTab(line: line)
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// The outline of a YAML stream: every key and element of every document,
/// for Go to Key. Empty when the text doesn't parse.
public enum YAMLOutline {
    public static func entries(for text: String, limit: Int = 200_000) -> [OutlineEntry] {
        guard let roots = try? YAMLValidator.compose(text) else { return [] }
        let lines = LineTable(text)
        var entries: [OutlineEntry] = []
        for (document, root) in roots.enumerated() {
            walk(root, path: "", document: document, lines: lines, into: &entries, limit: limit)
            if entries.count >= limit { break }
        }
        return entries
    }

    private static func walk(_ node: Node, path: String, document: Int, lines: LineTable,
                             into entries: inout [OutlineEntry], limit: Int) {
        func add(_ component: OutlinePath.Component, _ child: Node, at mark: Mark?) {
            guard entries.count < limit else { return }
            let childPath = OutlinePath.appending(component, to: path)
            let (kind, value): (OutlineEntry.Kind, String?) = switch child {
            case .mapping: (.object, nil)
            case .sequence: (.array, nil)
            default: (.scalar, child.scalar.map { JSONOutline.preview($0.string) })
            }
            let line = mark?.line ?? 1
            entries.append(OutlineEntry(path: childPath, name: OutlinePath.name(of: component), value: value,
                                        kind: kind, line: line,
                                        column: lines.utf16Column(line: line, scalarColumn: mark?.column ?? 1),
                                        document: document))
            walk(child, path: childPath, document: document, lines: lines, into: &entries, limit: limit)
        }
        switch node {
        case .mapping(let mapping):
            for (key, value) in mapping {
                add(.key(key.scalar?.string ?? "?"), value, at: key.mark)
            }
        case .sequence(let sequence):
            for (index, element) in sequence.enumerated() {
                add(.index(index), element, at: element.mark)
            }
        default:
            break
        }
    }
}

// MARK: - Lines

/// The text's lines, to turn libyaml's positions (columns in Unicode
/// scalars) into the editor's (UTF-16 units).
struct LineTable {
    private let lines: [Substring]

    init(_ text: String) {
        lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    }

    var count: Int { max(lines.count, 1) }

    /// The UTF-16 column of a 1-based column counted in Unicode scalars.
    func utf16Column(line: Int, scalarColumn: Int) -> Int {
        guard line >= 1, line <= lines.count else { return max(scalarColumn, 1) }
        var units = 0
        for (offset, scalar) in lines[line - 1].unicodeScalars.enumerated() {
            if offset >= scalarColumn - 1 { break }
            units += scalar.utf16.count
        }
        return units + 1 + max(0, scalarColumn - 1 - lines[line - 1].unicodeScalars.count)
    }

    func indentationHasTab(line: Int) -> Bool {
        guard line >= 1, line <= lines.count else { return false }
        return lines[line - 1].prefix { $0 == " " || $0 == "\t" }.contains("\t")
    }

    func leadingWhitespace(line: Int) -> Int {
        guard line >= 1, line <= lines.count else { return 0 }
        return lines[line - 1].prefix { $0 == " " || $0 == "\t" }.count
    }
}
