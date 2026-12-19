import MeridianFormats

/// One line of the OpenTofu pane's resource tree (ADR 0040): a module, a
/// resource, or, under an expanded resource, one of its attributes.
public struct TofuStateRow: Hashable, Sendable, Identifiable {
    public enum Content: Hashable, Sendable {
        /// An index into `TofuState.modules`.
        case module(Int)
        /// An index into `TofuState.resources`.
        case resource(Int)
        case fact(TofuResourceFact)
    }

    /// The module's or resource's address, or the resource's address and
    /// the attribute's name: stable across reloads of the state.
    public let id: String
    public let content: Content
    public let depth: Int
    public let isExpandable: Bool
    public let isExpanded: Bool
}

/// An attribute shown under an expanded resource.
public struct TofuResourceFact: Hashable, Sendable {
    public let name: String
    /// Nil when the attribute is sensitive: its value stays out of the
    /// tree (ADR 0004), and the inspector can reveal it.
    public let value: String?

    public init(name: String, value: String?) {
        self.name = name
        self.value = value
    }
}

/// Flattens a state into the rows the tree shows, as the file tree does
/// (ADR 0005): only expanded modules and resources add rows, so a
/// 5k-resource state costs what is on view.
public enum TofuStateRows {
    /// `expanded` holds the addresses of the expanded modules and resources.
    public static func rows(of state: TofuState, expanded: Set<String>) -> [TofuStateRow] {
        var rows: [TofuStateRow] = []
        append(state.root, depth: 0, of: state, expanded: expanded, to: &rows)
        return rows
    }

    /// A module's calls first, then its resources, in state order.
    private static func append(_ module: TofuStateModule, depth: Int, of state: TofuState,
                               expanded: Set<String>, to rows: inout [TofuStateRow]) {
        for index in module.children {
            let child = state.modules[index]
            let isExpanded = expanded.contains(child.address)
            rows.append(TofuStateRow(id: child.address, content: .module(index), depth: depth,
                                     isExpandable: true, isExpanded: isExpanded))
            if isExpanded { append(child, depth: depth + 1, of: state, expanded: expanded, to: &rows) }
        }
        for index in module.resources {
            let resource = state.resources[index]
            // Nothing to expand without attributes (`tofu state list`).
            let isExpandable = resource.offset != nil
            let isExpanded = isExpandable && expanded.contains(resource.address)
            rows.append(TofuStateRow(id: resource.address, content: .resource(index), depth: depth,
                                     isExpandable: isExpandable, isExpanded: isExpanded))
            guard isExpanded else { continue }
            rows += facts(of: resource, in: state).map { fact in
                TofuStateRow(id: resource.address + " " + fact.name, content: .fact(fact), depth: depth + 1,
                             isExpandable: false, isExpanded: false)
            }
        }
    }

    // MARK: Facts

    /// Attributes that say most about a resource, in the order they show
    /// after its id.
    private static let preferred = [
        "name", "bucket", "function_name", "identifier", "arn", "region", "availability_zone",
        "instance_type", "instance_class", "engine", "engine_version", "runtime", "vpc_id", "subnet_id",
        "cidr_block", "private_ip", "public_ip", "endpoint", "dns_name", "domain_name", "fqdn", "type",
        "status", "description",
    ]
    /// Attributes shown at most, the id and the provider aside.
    private static let limit = 6

    /// What an expanded resource shows: its id, then up to `limit` of its
    /// attributes (the well-known ones first, then other plain text and
    /// numbers in state order), then its provider. Empty values and ones
    /// already shown, such as a bucket name equal to the id, are left out;
    /// the inspector in the editor area has everything.
    public static func facts(of resource: TofuStateResource, in state: TofuState) -> [TofuResourceFact] {
        guard let node = state.node(of: resource) else { return [] }
        let mask = SensitiveMask(resource: node)
        var names: [String] = []
        var values: [String: String] = [:]
        node.node(atPath: ["values"])?.forEachChild { child in
            guard let name = child.key, child.node.kind == .string || child.node.kind == .number,
                  let value = child.node.displayValue, !value.isEmpty else { return true }
            names.append(name)
            values[name] = value
            return true
        }
        var facts: [TofuResourceFact] = []
        var shown: Set<String> = []
        func add(_ name: String) {
            guard let value = values.removeValue(forKey: name) else { return }
            if mask.containsSensitive([.key(name)]) {
                facts.append(TofuResourceFact(name: name, value: nil))
            } else if shown.insert(value).inserted {
                facts.append(TofuResourceFact(name: name, value: value))
            }
        }
        add("id")
        let full = facts.count + limit
        for name in preferred + names {
            if facts.count >= full { break }
            add(name)
        }
        if let provider = resource.providerName {
            let short = provider.split(separator: "/").suffix(2).joined(separator: "/")
            // An attribute called "provider" keeps the name: rows are
            // identified by it.
            if !facts.contains(where: { $0.name == "provider" }) {
                facts.append(TofuResourceFact(name: "provider", value: short))
            }
        }
        return facts
    }
}
