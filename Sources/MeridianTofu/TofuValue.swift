import Foundation

/// One JSON value from tofu's machine-readable output, as a Sendable value
/// type: a plan's `before` and `after` objects and the masks that go with
/// them (`after_unknown`, `before_sensitive`).
///
/// Plans are read whole (unlike states, which use the lazy DOM, ADR 0028):
/// they list only what changes, so they stay small, and the plan view needs
/// every value to compare. Objects keep their keys sorted, as tofu writes
/// them, so diffs list attributes in a stable order.
public indirect enum TofuValue: Hashable, Sendable {
    case null
    case bool(Bool)
    /// Kept as text, as tofu printed it (`80`, `1.5`), so large integers
    /// and IDs aren't rounded through `Double`.
    case number(String)
    case string(String)
    case array([TofuValue])
    case object([String: TofuValue])

    /// Converts what `JSONSerialization` returns.
    public init(json: Any?) {
        switch json {
        case nil, is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.stringValue)
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(array.map { TofuValue(json: $0) })
        case let object as [String: Any]:
            self = .object(object.mapValues { TofuValue(json: $0) })
        default:
            self = .null
        }
    }

    /// Parses a JSON document.
    public init(data: Data) throws {
        self.init(json: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    // MARK: Access

    public var isNull: Bool { self == .null }

    /// An object's or array's children by path component; nil for leaves.
    public subscript(component: TofuPathComponent) -> TofuValue? {
        switch (self, component) {
        case (.object(let object), .key(let key)): object[key]
        case (.array(let array), .index(let index)): index >= 0 && index < array.count ? array[index] : nil
        default: nil
        }
    }

    public var string: String? {
        if case .string(let value) = self { value } else { nil }
    }

    public var object: [String: TofuValue]? {
        if case .object(let value) = self { value } else { nil }
    }

    public var array: [TofuValue]? {
        if case .array(let value) = self { value } else { nil }
    }

    /// Whether the value is an object or an array.
    public var isContainer: Bool {
        switch self {
        case .object, .array: true
        default: false
        }
    }

    /// For masks (`after_unknown`, `*_sensitive`): whether `path` is
    /// marked. `true` marks a whole subtree, so a mark on any prefix of
    /// the path counts.
    public func marks(_ path: [TofuPathComponent]) -> Bool {
        var node = self
        for component in path {
            if node == .bool(true) { return true }
            guard let next = node[component] else { return false }
            node = next
        }
        return node == .bool(true)
    }

    /// The mask below `component`: the child, or the whole mask when it is
    /// `true` (which covers every child).
    public func mask(below component: TofuPathComponent) -> TofuValue? {
        self == .bool(true) ? self : self[component]
    }

    /// Whether any value at or below this mask node is marked.
    public var marksAnything: Bool {
        switch self {
        case .bool(let value): value
        case .array(let array): array.contains { $0.marksAnything }
        case .object(let object): object.values.contains { $0.marksAnything }
        default: false
        }
    }

    // MARK: Display

    /// The value as tofu would print it in HCL-ish form: strings quoted,
    /// numbers and booleans bare, containers compact (`["a", "b"]`,
    /// `{ env = "prod" }`), `null`.
    public var display: String {
        switch self {
        case .null: "null"
        case .bool(let value): value ? "true" : "false"
        case .number(let value): value
        case .string(let value): Self.quote(value)
        case .array(let array): array.isEmpty ? "[]" : "[" + array.map(\.display).joined(separator: ", ") + "]"
        case .object(let object):
            object.isEmpty ? "{}"
                : "{ " + object.keys.sorted().map { "\(TofuPathComponent.key($0).objectKey) = \(object[$0]!.display)" }
                    .joined(separator: ", ") + " }"
        }
    }

    static func quote(_ string: String) -> String {
        var result = "\""
        for character in string {
            switch character {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            default: result.append(character)
            }
        }
        return result + "\""
    }
}

/// One step into a value: an object key or an array index. Paths of these
/// address attributes in plans (`replace_paths`) and diffs.
public enum TofuPathComponent: Hashable, Sendable {
    case key(String)
    case index(Int)

    /// From a `replace_paths` element: strings are keys, numbers indexes.
    init?(_ value: TofuValue) {
        switch value {
        case .string(let key): self = .key(key)
        case .number(let number): guard let index = Int(number) else { return nil }; self = .index(index)
        default: return nil
        }
    }

    /// The key as it reads inside an object: bare when it is an
    /// identifier, quoted otherwise.
    var objectKey: String {
        guard case .key(let key) = self else { return "" }
        return Self.isIdentifier(key) ? key : TofuValue.quote(key)
    }

    static func isIdentifier(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, first == "_" || CharacterSet.letters.contains(first) else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return key.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// A path as tofu writes attribute references: `tags.env`,
    /// `ingress[0].cidr_blocks`, `tags["kubernetes.io/role"]`.
    public static func display(_ path: [TofuPathComponent]) -> String {
        var text = ""
        for component in path {
            switch component {
            case .index(let index):
                text += "[\(index)]"
            case .key(let key):
                if isIdentifier(key) {
                    text += text.isEmpty ? key : "." + key
                } else {
                    text += "[\(TofuValue.quote(key))]"
                }
            }
        }
        return text
    }
}
