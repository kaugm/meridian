/// A parsed JSON document that decodes nothing until asked (ADR 0003).
///
/// Parsing checks the syntax and records only where each object and array
/// starts and ends. A node is then just an offset into the bytes: its
/// children are found by scanning its own level, jumping over nested
/// containers through that index, and strings and numbers are decoded when
/// read. So a 50 MB state file opens in the inspector after one pass, and
/// expanding a node costs only that node's direct children. Keys keep their
/// order and numbers their exact spelling, since both are read from the
/// text. The JSON inspector, and later the tofu state and plan views, use it.
public final class JSONDocument: Sendable {
    /// The document's UTF-8 text.
    public let bytes: [UInt8]
    /// Where each object and array starts, in document order (so sorted),
    /// and the offset of its closing bracket.
    private let containerStarts: [Int]
    private let containerEnds: [Int]
    /// Where the top-level value starts.
    private let rootOffset: Int

    /// Parses `bytes`; throws the first syntax error. Duplicate keys aren't
    /// looked for here (`JSONParser.check` does that for the editor).
    public init(bytes: [UInt8]) throws(JSONIssue) {
        self.bytes = bytes
        let result: Result<JSONScanner, JSONIssue> = bytes.withUnsafeBufferPointer { buffer in
            var scanner = JSONScanner(buffer, checksDuplicates: false, recordsContainers: true)
            do throws(JSONIssue) {
                try scanner.run()
                return .success(scanner)
            } catch {
                return .failure(error)
            }
        }
        let scanner = try result.get()
        containerStarts = scanner.containerStarts
        containerEnds = scanner.containerEnds
        var offset = 0
        while offset < bytes.count, Self.isWhitespace(bytes[offset]) { offset += 1 }
        rootOffset = offset
    }

    public convenience init(text: String) throws(JSONIssue) {
        try self.init(bytes: Array(text.utf8))
    }

    public var root: JSONNode { JSONNode(document: self, offset: rootOffset) }

    // MARK: Scanning

    /// The offset just past the value starting at `offset`.
    func end(ofValueAt offset: Int) -> Int {
        switch bytes[offset] {
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            return closingBracket(ofContainerAt: offset) + 1
        case UInt8(ascii: "\""):
            var index = offset + 1
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\\"): index += 2
                case UInt8(ascii: "\""): return index + 1
                default: index += 1
                }
            }
            return bytes.count
        default:
            var index = offset
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: ","), UInt8(ascii: "]"), UInt8(ascii: "}"), 0x20, 0x0A, 0x0D, 0x09: return index
                default: index += 1
                }
            }
            return index
        }
    }

    /// The offset of the bracket closing the container at `offset`, found
    /// by binary search in the index.
    func closingBracket(ofContainerAt offset: Int) -> Int {
        var low = 0
        var high = containerStarts.count
        while low < high {
            let middle = (low + high) / 2
            if containerStarts[middle] < offset { low = middle + 1 } else { high = middle }
        }
        return containerEnds[low]
    }

    func skipWhitespace(from offset: Int) -> Int {
        var index = offset
        while index < bytes.count, Self.isWhitespace(bytes[index]) { index += 1 }
        return index
    }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09
    }

    /// The decoded contents of the string whose opening quote is at `offset`.
    func string(at offset: Int) -> String {
        let end = end(ofValueAt: offset)
        return bytes.withUnsafeBufferPointer { buffer in
            JSONStrings.decode(UnsafeBufferPointer(rebasing: buffer[(offset + 1)..<(end - 1)]))
        }
    }

    /// The source text of `range`.
    func text(_ range: Range<Int>) -> String {
        bytes.withUnsafeBufferPointer { String(decoding: UnsafeBufferPointer(rebasing: $0[range]), as: UTF8.self) }
    }
}

/// One value in a `JSONDocument`: an offset, read on demand.
public struct JSONNode: Sendable {
    public enum Kind: Sendable {
        case object, array, string, number, bool, null
    }

    public let document: JSONDocument
    /// Where the value starts, in UTF-8 bytes.
    public let offset: Int

    /// The value starting at `offset`, which must be where a value starts
    /// (an offset an earlier node gave, kept to find the node again).
    public init(document: JSONDocument, offset: Int) {
        self.document = document
        self.offset = offset
    }

    public var kind: Kind {
        switch document.bytes[offset] {
        case UInt8(ascii: "{"): .object
        case UInt8(ascii: "["): .array
        case UInt8(ascii: "\""): .string
        case UInt8(ascii: "t"), UInt8(ascii: "f"): .bool
        case UInt8(ascii: "n"): .null
        default: .number
        }
    }

    public var isContainer: Bool { kind == .object || kind == .array }

    /// Just past the value's last byte.
    public var end: Int { document.end(ofValueAt: offset) }

    /// The value as written: `"a\n"` with its quotes and escapes, `1.50e+3`.
    public var literal: String { document.text(offset..<end) }

    /// A string's decoded text; nil for other kinds.
    public var stringValue: String? {
        kind == .string ? document.string(at: offset) : nil
    }

    /// What a person reads: a string's text without quotes, a number or
    /// literal as written, nil for objects and arrays.
    public var displayValue: String? {
        switch kind {
        case .object, .array: nil
        case .string: stringValue
        default: literal
        }
    }

    /// The direct children, in order: keys for an object's members,
    /// indices for an array's elements. Empty for scalars.
    public var children: [JSONChild] {
        guard isContainer else { return [] }
        var children: [JSONChild] = []
        forEachChild { children.append($0); return true }
        return children
    }

    /// The number of direct children (a scan of this level only).
    public var childCount: Int {
        guard isContainer else { return 0 }
        var count = 0
        forEachChild(decodingKeys: false) { _ in count += 1; return true }
        return count
    }

    /// Calls `body` with each direct child until it returns false.
    public func forEachChild(decodingKeys: Bool = true, _ body: (JSONChild) -> Bool) {
        guard isContainer else { return }
        let isObject = kind == .object
        let bytes = document.bytes
        var index = document.skipWhitespace(from: offset + 1)
        var position = 0
        while index < bytes.count, bytes[index] != UInt8(ascii: "}"), bytes[index] != UInt8(ascii: "]") {
            var key: String?
            var keyOffset: Int?
            if isObject {
                keyOffset = index
                key = decodingKeys ? document.string(at: index) : nil
                index = document.end(ofValueAt: index)
                index = document.skipWhitespace(from: index) + 1   // the colon
                index = document.skipWhitespace(from: index)
            }
            let node = JSONNode(document: document, offset: index)
            if !body(JSONChild(key: key, keyOffset: keyOffset, index: position, node: node)) { return }
            position += 1
            index = document.skipWhitespace(from: document.end(ofValueAt: index))
            if index < bytes.count, bytes[index] == UInt8(ascii: ",") {
                index = document.skipWhitespace(from: index + 1)
            }
        }
    }

    /// The node at `path` (keys, and indices as strings for arrays), or nil.
    public func node(atPath path: [String]) -> JSONNode? {
        var node = self
        for component in path {
            var found: JSONNode?
            let index = Int(component)
            node.forEachChild { child in
                if child.key == component || (child.key == nil && child.index == index) {
                    found = child.node
                    return false
                }
                return true
            }
            guard let next = found else { return nil }
            node = next
        }
        return node
    }
}

/// A member of an object (with its key) or an element of an array.
public struct JSONChild: Sendable {
    /// The member's key; nil for array elements, and when keys weren't decoded.
    public let key: String?
    /// Where the key's opening quote is, for objects.
    public let keyOffset: Int?
    /// The position among its siblings.
    public let index: Int
    public let node: JSONNode

    /// How the child appears in a path: `name`, `["dotted.key"]` or `[3]`.
    public var pathComponent: OutlinePath.Component {
        key.map(OutlinePath.Component.key) ?? .index(index)
    }
}

// MARK: - Positions and search

extension JSONDocument {
    /// The 1-based line and UTF-16 column of a byte offset, to show a node
    /// in the editor or report an error.
    public func position(of offset: Int) -> (line: Int, column: Int) {
        bytes.withUnsafeBufferPointer { buffer in
            var positions = TextPositions(buffer)
            return positions.position(of: offset)
        }
    }

    /// The 1-based line and UTF-16 column of `issue` in `bytes`.
    public static func position(of issue: JSONIssue, in bytes: [UInt8]) -> (line: Int, column: Int) {
        bytes.withUnsafeBufferPointer { buffer in
            var positions = TextPositions(buffer)
            return positions.position(of: issue.offset)
        }
    }
}

/// A key or value found by the JSON inspector's filter.
public struct JSONMatch: Hashable, Sendable {
    /// From the root, to reveal it in the outline.
    public let components: [OutlinePath.Component]
    public let path: String
    /// The scalar's value as read, or nil for an object or array.
    public let value: String?
    /// Where its key (or, for an element, its value) starts.
    public let offset: Int
}

/// The JSON inspector's filter: every member whose key, or scalar whose
/// value, contains the query (ignoring case), in document order. A query
/// with a `.` or `[` is also read as a path, as `OutlinePath` writes them:
/// `values.private_key` finds the member whose path ends in it
/// (`attributes.values.private_key`, `values.private_key_pem`), but not
/// the members below it.
public enum JSONSearch {
    /// At most `limit` matches; `isCancelled` is polled now and then so a
    /// newer query can stop a long walk over a large document.
    ///
    /// The search starts at `root` (the document's root by default; a
    /// state resource's object for the resource inspector), and paths are
    /// relative to it. Values at paths `isHidden` returns true for (tofu's
    /// sensitive values) never match and are never reported: a hidden
    /// member is found by its key only, without its value.
    public static func matches(in document: JSONDocument, root: JSONNode? = nil, query: String, limit: Int = 1_000,
                               isHidden: ([OutlinePath.Component]) -> Bool = { _ in false },
                               isCancelled: () -> Bool = { false }) -> [JSONMatch] {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return [] }
        // jq writes `.values.key`; paths here have no leading dot.
        let pathNeedle: String? = needle.contains(".") || needle.contains("[")
            ? String(needle.drop { $0 == "." }) : nil
        var matches: [JSONMatch] = []
        var visited = 0
        var stack: [(node: JSONNode, components: [OutlinePath.Component], path: String)] = [(root ?? document.root, [], "")]
        while let top = stack.popLast(), matches.count < limit {
            var containers: [(JSONNode, [OutlinePath.Component], String)] = []
            top.node.forEachChild { child in
                visited += 1
                if visited % 10_000 == 0, isCancelled() { return false }
                let component = child.pathComponent
                let path = OutlinePath.appending(component, to: top.path)
                let components = top.components + [component]
                let hidden = isHidden(components)
                let value = hidden ? nil : child.node.displayValue
                if child.key?.lowercased().contains(needle) == true || value?.lowercased().contains(needle) == true
                    || pathNeedle.map({ Self.path(path, parent: top.path, endsWithin: $0) }) == true {
                    matches.append(JSONMatch(components: components, path: path, value: value.map(JSONOutline.preview),
                                             offset: child.keyOffset ?? child.node.offset))
                }
                if child.node.isContainer, !hidden { containers.append((child.node, components, path)) }
                return matches.count < limit
            }
            if isCancelled() { return matches }
            stack.append(contentsOf: containers.reversed())
        }
        return matches.sorted { $0.offset < $1.offset }
    }

    /// `needle` occurs in `path` and reaches into its last component (the
    /// part after `parent`), so a member matches and its descendants,
    /// whose paths merely contain it, don't.
    static func path(_ path: String, parent: String, endsWithin needle: String) -> Bool {
        guard !needle.isEmpty else { return false }
        let lowered = Array(path.lowercased())
        let target = Array(needle)
        guard lowered.count >= target.count else { return false }
        // The match must end after the parent's last character.
        let firstStart = max(0, parent.lowercased().count - target.count + 1)
        guard firstStart <= lowered.count - target.count else { return false }
        for start in firstStart...(lowered.count - target.count) where lowered[start] == target[0] {
            if lowered[start..<(start + target.count)].elementsEqual(target) { return true }
        }
        return false
    }
}
