import Foundation
import MeridianCore

/// One key or element in a JSON or YAML document, for Go to Key and the
/// Kubernetes document list.
///
/// Every value gets an entry: `spec`, `spec.template`, …,
/// `spec.template.spec.containers[0].image`. The position is the key's (or,
/// for an array element, the element's), where the editor puts the caret.
public struct OutlineEntry: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case object, array, scalar
    }

    /// `spec.containers[0].image`, as `OutlinePath` writes it.
    public let path: String
    /// The last component as shown in a list: `image`, `[0]`.
    public let name: String
    /// A scalar's value as a person reads it; nil for objects and arrays.
    public let value: String?
    public let kind: Kind
    /// 1-based line and UTF-16 column.
    public let line: Int
    public let column: Int
    /// The YAML document it belongs to (0 for JSON and single documents).
    public let document: Int

    public init(path: String, name: String, value: String?, kind: Kind, line: Int, column: Int, document: Int = 0) {
        self.path = path
        self.name = name
        self.value = value
        self.kind = kind
        self.line = line
        self.column = column
        self.document = document
    }
}

/// How paths are written: dots between plain keys, brackets for indices
/// and for keys that aren't plain identifiers, as `jq` and `yq` do:
/// `spec.containers[0].image`, `metadata.annotations["app.kubernetes.io/name"]`.
public enum OutlinePath {
    public enum Component: Hashable, Sendable {
        case key(String)
        case index(Int)
    }

    /// Appends `component` to `path`.
    public static func appending(_ component: Component, to path: String) -> String {
        switch component {
        case .index(let index):
            return path + "[\(index)]"
        case .key(let key):
            if isPlain(key) { return path.isEmpty ? key : path + "." + key }
            return path + "[\"" + key.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\"]"
        }
    }

    /// How a component reads on its own, as the last part of a path.
    public static func name(of component: Component) -> String {
        switch component {
        case .index(let index): "[\(index)]"
        case .key(let key): key
        }
    }

    /// Letters, digits, `_` and `-`, not starting with a digit.
    private static func isPlain(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, !("0"..."9").contains(first) else { return false }
        return key.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
                || scalar == "_" || scalar == "-" || scalar == "$" || scalar == "@"
        }
    }
}

/// The outline of a JSON document: every member and element, in document
/// order, for Go to Key.
public enum JSONOutline {
    /// The entries of `text`, at most `limit`; empty when it doesn't parse.
    public static func entries(for text: String, limit: Int = 200_000) -> [OutlineEntry] {
        guard let document = try? JSONDocument(text: text) else { return [] }
        return entries(for: document, limit: limit)
    }

    /// The entries of `document`, at most `limit`.
    public static func entries(for document: JSONDocument, limit: Int = 200_000) -> [OutlineEntry] {
        // A walk in document order visits offsets in increasing order, so
        // positions are found in one pass over the text.
        var raw: [(path: String, name: String, value: String?, kind: OutlineEntry.Kind, offset: Int)] = []
        var stack: [(node: JSONNode, path: String)] = [(document.root, "")]
        // Children are pushed in reverse so they pop in order.
        while let top = stack.popLast(), raw.count < limit {
            let (node, path) = top
            var children: [(JSONNode, String)] = []
            node.forEachChild { child in
                let component = child.pathComponent
                let childPath = OutlinePath.appending(component, to: path)
                let kind: OutlineEntry.Kind = switch child.node.kind {
                case .object: .object
                case .array: .array
                default: .scalar
                }
                children.append((child.node, childPath))
                raw.append((childPath, OutlinePath.name(of: component), child.node.displayValue, kind,
                            child.keyOffset ?? child.node.offset))
                return true
            }
            // Entries are appended level by level, so restore document order
            // below; descending into containers keeps the walk depth-first.
            for child in children.reversed() where child.0.isContainer {
                stack.append(child)
            }
        }
        raw.sort { $0.offset < $1.offset }
        if raw.count > limit { raw.removeLast(raw.count - limit) }
        return document.bytes.withUnsafeBufferPointer { buffer in
            var positions = TextPositions(buffer)
            return raw.map { entry in
                let (line, column) = positions.position(of: entry.offset)
                return OutlineEntry(path: entry.path, name: entry.name, value: entry.value.map(Self.preview),
                                    kind: entry.kind, line: line, column: column)
            }
        }
    }

    /// A value cut to one line of reasonable length for a list.
    static func preview(_ value: String) -> String {
        let line = value.prefix(200).split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return line.count < value.count ? line + "…" : line
    }
}

/// Go to Key's search over an outline.
///
/// By default the query fuzzy-matches whole paths, so `contimage` finds
/// `spec.template.spec.containers[0].image` (spaces are ignored, as paths
/// have none). Two prefixes narrow it: `key:` matches only the last key
/// (`key:image`), `value:` finds scalars whose value contains the text
/// (`value:nginx`).
public enum OutlineSearch {
    public enum Mode: Equatable, Sendable {
        case path, key, value
    }

    /// The mode a query asks for and the text to look for.
    public static func parse(_ query: String) -> (mode: Mode, text: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        for (prefix, mode) in [("key:", Mode.key), ("value:", .value)] where lower.hasPrefix(prefix) {
            return (mode, String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
        }
        return (.path, trimmed)
    }

    /// The best `limit` matches: by score for paths and keys (document
    /// order among equals), in document order for values. An empty query
    /// lists the first entries.
    public static func filter(_ entries: [OutlineEntry], query: String, limit: Int = 200,
                              isCancelled: () -> Bool = { false }) -> [OutlineEntry] {
        let (mode, text) = parse(query)
        switch mode {
        case .value:
            let needle = text.lowercased()
            var found: [OutlineEntry] = []
            for entry in entries where entry.value != nil {
                if needle.isEmpty || entry.value!.lowercased().contains(needle) {
                    found.append(entry)
                    if found.count == limit { break }
                }
            }
            return found
        case .path, .key:
            let needle = text.filter { $0 != " " }
            guard !needle.isEmpty else { return Array(entries.prefix(limit)) }
            var scored: [(score: Int, index: Int)] = []
            for (index, entry) in entries.enumerated() {
                if index % 5_000 == 0, isCancelled() { return [] }
                if let match = FuzzyMatch.match(needle, in: mode == .key ? entry.name : entry.path) {
                    scored.append((match.score, index))
                }
            }
            scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            return scored.prefix(limit).map { entries[$0.index] }
        }
    }
}
