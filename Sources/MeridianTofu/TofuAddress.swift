/// A resource instance address, taken apart: `module.net["a"].aws_subnet.private[0]`
/// is module `module.net["a"]`, type `aws_subnet`, name `private`, key `0`.
///
/// `tofu show -json` gives these parts as fields, but `tofu state list`
/// (the fallback when a state can't be read as JSON) gives only addresses,
/// and the source link needs the module path without its instance keys.
/// Dots inside brackets and quotes (`["a.b"]`) don't split the address.
public struct TofuAddress: Hashable, Sendable {
    public enum Mode: String, Sendable {
        case managed, data
    }

    /// The containing module's address, empty for the root module.
    public var module: String
    public var mode: Mode
    public var type: String
    public var name: String
    /// The instance key as written, without brackets (`0`, `"a"`), if any.
    public var key: String?

    public init(module: String, mode: Mode, type: String, name: String, key: String?) {
        self.module = module
        self.mode = mode
        self.type = type
        self.name = name
        self.key = key
    }

    /// Parses a full address; nil when it isn't one (`tofu state list`
    /// prints nothing else, but its output is checked all the same).
    public init?(_ address: String) {
        var segments = Self.segments(address)
        var modules: [String] = []
        while segments.count >= 2, segments[0] == "module" {
            modules.append("module." + segments[1])
            segments.removeFirst(2)
        }
        var mode = Mode.managed
        if segments.first == "data" {
            mode = .data
            segments.removeFirst()
        }
        guard segments.count == 2, !segments[0].isEmpty else { return nil }
        let (name, key) = Self.splitKey(segments[1])
        guard !name.isEmpty else { return nil }
        self.init(module: modules.joined(separator: "."), mode: mode, type: segments[0], name: name, key: key)
    }

    /// The address within its module: `aws_subnet.private[0]`, `data.aws_ami.ubuntu`.
    public var local: String {
        (mode == .data ? "data." : "") + type + "." + name + (key.map { "[\($0)]" } ?? "")
    }

    /// The full address, as tofu writes it.
    public var full: String {
        module.isEmpty ? local : module + "." + local
    }

    /// The module calls from the root, without instance keys:
    /// `module.net["a"].module.subnets` is `["net", "subnets"]`. This is
    /// how `.terraform/modules/modules.json` keys them (`net.subnets`).
    public static func moduleNames(_ module: String) -> [String] {
        let segments = segments(module)
        var names: [String] = []
        var index = 0
        while index + 1 < segments.count, segments[index] == "module" {
            names.append(splitKey(segments[index + 1]).name)
            index += 2
        }
        return names
    }

    /// Splits at dots outside brackets and quotes.
    static func segments(_ address: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var depth = 0
        var inQuotes = false
        var escaped = false
        for character in address {
            if inQuotes {
                current.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inQuotes = false
                }
                continue
            }
            switch character {
            case "\"": inQuotes = true
            case "[": depth += 1
            case "]": depth -= 1
            case "." where depth == 0:
                segments.append(current)
                current = ""
                continue
            default: break
            }
            current.append(character)
        }
        segments.append(current)
        return segments
    }

    /// `private["a"]` → (`private`, `"a"`).
    static func splitKey(_ segment: String) -> (name: String, key: String?) {
        guard let open = segment.firstIndex(of: "["), segment.hasSuffix("]") else { return (segment, nil) }
        let key = segment[segment.index(after: open)..<segment.index(before: segment.endIndex)]
        return (String(segment[..<open]), String(key))
    }
}
