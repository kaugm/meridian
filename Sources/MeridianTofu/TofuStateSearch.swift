import Foundation
import MeridianFormats

/// Which of a resource's values are sensitive, from its `sensitive_values`
/// (ADR 0004: never shown unless revealed one by one).
///
/// `tofu show -json` writes sensitive values in the clear under `values`
/// and mirrors their shape under `sensitive_values`, with `true` where a
/// value (or a whole object or list) is sensitive. Paths here are relative
/// to `values`.
public struct SensitiveMask: Sendable {
    private let root: JSONNode?

    /// The mask of a resource object (`values` beside `sensitive_values`).
    public init(resource: JSONNode) {
        root = resource.node(atPath: ["sensitive_values"])
    }

    /// No value is sensitive.
    public static let none = SensitiveMask(root: nil)

    private init(root: JSONNode?) {
        self.root = root
    }

    /// Whether the value at `path` (below `values`), or anything holding
    /// it, is marked sensitive.
    public func isSensitive(_ path: [OutlinePath.Component]) -> Bool {
        guard var node = root else { return false }
        for component in path {
            if Self.isTrue(node) { return true }
            guard node.isContainer, let next = Self.child(of: node, component) else { return false }
            node = next
        }
        return Self.isTrue(node)
    }

    /// Whether anything at or below `path` is sensitive: a container that
    /// holds a secret can't have its text copied or searched either.
    public func containsSensitive(_ path: [OutlinePath.Component]) -> Bool {
        if isSensitive(path) { return true }
        guard var node = root else { return false }
        for component in path {
            guard node.isContainer, let next = Self.child(of: node, component) else { return false }
            node = next
        }
        return Self.anyTrue(node)
    }

    private static func isTrue(_ node: JSONNode) -> Bool {
        node.kind == .bool && node.literal == "true"
    }

    private static func anyTrue(_ node: JSONNode) -> Bool {
        if isTrue(node) { return true }
        var found = false
        node.forEachChild(decodingKeys: false) { child in
            found = anyTrue(child.node)
            return !found
        }
        return found
    }

    private static func child(of node: JSONNode, _ component: OutlinePath.Component) -> JSONNode? {
        var found: JSONNode?
        node.forEachChild { child in
            if child.pathComponent == component {
                found = child.node
                return false
            }
            return true
        }
        return found
    }
}

/// The state tree's search (Phase 10): words that must all match.
///
/// A plain word matches a resource whose address or type contains it,
/// ignoring case (`s3`, `aws_vpc`, `module.net`, `private["a"]`). A word
/// with `=` matches an attribute: `tags.env=prod` looks for `values.tags.env`
/// containing `prod`; `ami=` for any non-null `ami`. Sensitive attributes
/// never match, so a search can't tell what a hidden value is.
public struct TofuStateQuery: Equatable, Sendable {
    public struct Attribute: Equatable, Sendable {
        public let path: [String]
        public let value: String
    }

    public var terms: [String] = []
    public var attributes: [Attribute] = []

    public init(_ text: String) {
        for word in text.split(whereSeparator: \.isWhitespace) {
            if let equals = word.firstIndex(of: "="), equals != word.startIndex {
                let path = word[..<equals].split(separator: ".").map(String.init)
                let value = String(word[word.index(after: equals)...]).lowercased()
                attributes.append(Attribute(path: path, value: value))
            } else {
                terms.append(word.lowercased())
            }
        }
    }

    public var isEmpty: Bool { terms.isEmpty && attributes.isEmpty }

    /// Whether this looks like a resource type or address rather than text
    /// (`aws_vpc`, `aws_vpc.main`, `module.net.aws_subnet`): used to hint
    /// at the state search.
    public static func looksLikeResource(_ text: String) -> Bool {
        let word = text.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty, !word.contains(" ") else { return false }
        if word.hasPrefix("module.") || word.hasPrefix("data.") { return true }
        let head = word.split(separator: ".").first.map(String.init) ?? word
        guard let underscore = head.firstIndex(of: "_"), underscore != head.startIndex else { return false }
        return head.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" }
    }
}

/// A resource the search found, with what to highlight in its address.
public struct TofuStateMatch: Hashable, Sendable {
    /// Index into `TofuState.resources`.
    public let resource: Int
    /// UTF-16 ranges of the address that matched a term.
    public let ranges: [Range<Int>]
}

/// An output the search found, with what to highlight in its address
/// (`output.vpc_id`).
public struct TofuOutputMatch: Hashable, Sendable {
    public let output: TofuStateOutput
    public let ranges: [Range<Int>]
}

public enum TofuStateSearch {
    /// The outputs matching `query`, in name order: every word must be in
    /// the name, or start the address (`output.vpc`; `output.` alone lists
    /// them all). Words about attributes match resources only, and values
    /// are never matched, so a search can't tell what a sensitive one is.
    public static func outputs(in state: TofuState, query: TofuStateQuery) -> [TofuOutputMatch] {
        guard !query.terms.isEmpty, query.attributes.isEmpty else { return [] }
        return state.outputs.compactMap { output in
            let name = output.name.lowercased()
            let address = output.address.lowercased()
            guard query.terms.allSatisfy({ name.contains($0) || address.hasPrefix($0) && $0.contains(".") })
            else { return nil }
            return TofuOutputMatch(output: output, ranges: ranges(of: query.terms, in: output.address))
        }
    }

    /// The resources matching `query`, in state order. `isCancelled` is
    /// polled now and then so a newer query can stop a long search.
    public static func matches(in state: TofuState, query: TofuStateQuery, limit: Int = 10_000,
                               isCancelled: () -> Bool = { false }) -> [TofuStateMatch] {
        guard !query.isEmpty else { return [] }
        var matches: [TofuStateMatch] = []
        for (index, resource) in state.resources.enumerated() {
            if index % 500 == 0, isCancelled() { break }
            let address = resource.address.lowercased()
            let type = resource.parts.type.lowercased()
            guard query.terms.allSatisfy({ address.contains($0) || type.contains($0) }) else { continue }
            if !query.attributes.isEmpty {
                guard let node = state.node(of: resource), attributesMatch(query.attributes, node) else { continue }
            }
            matches.append(TofuStateMatch(resource: index, ranges: ranges(of: query.terms, in: resource.address)))
            if matches.count >= limit { break }
        }
        return matches
    }

    private static func attributesMatch(_ attributes: [TofuStateQuery.Attribute], _ resource: JSONNode) -> Bool {
        guard let values = resource.node(atPath: ["values"]) else { return false }
        let mask = SensitiveMask(resource: resource)
        return attributes.allSatisfy { attribute in
            guard let node = values.node(atPath: attribute.path), node.kind != .null else { return false }
            let components = attribute.path.map { Int($0).map(OutlinePath.Component.index) ?? .key($0) }
            if mask.containsSensitive(components) { return false }
            if attribute.value.isEmpty { return true }
            guard let value = node.displayValue else { return false }
            return value.lowercased().contains(attribute.value)
        }
    }

    /// Where each term occurs in `address` (every occurrence), merged.
    static func ranges(of terms: [String], in address: String) -> [Range<Int>] {
        let haystack = Array(address.lowercased().utf16)
        var found: [Range<Int>] = []
        for term in terms {
            let needle = Array(term.utf16)
            guard !needle.isEmpty, needle.count <= haystack.count else { continue }
            var start = 0
            while start + needle.count <= haystack.count {
                if haystack[start..<(start + needle.count)].elementsEqual(needle) {
                    found.append(start..<(start + needle.count))
                    start += needle.count
                } else {
                    start += 1
                }
            }
        }
        found.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int>] = []
        for range in found {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}
