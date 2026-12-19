import Foundation
import MeridianFormats

/// One resource instance in a state.
public struct TofuStateResource: Hashable, Sendable {
    /// The full address, as tofu writes it.
    public let address: String
    public let parts: TofuAddress
    /// `registry.opentofu.org/hashicorp/aws`; nil from `tofu state list`.
    public let providerName: String?
    /// Where the resource's object starts in the `show -json` document;
    /// nil from `tofu state list`, whose resources are read one by one
    /// with `tofu state show`.
    public let offset: Int?

    public init(address: String, parts: TofuAddress, providerName: String?, offset: Int?) {
        self.address = address
        self.parts = parts
        self.providerName = providerName
        self.offset = offset
    }
}

/// A module in the state tree: its resources and the modules it calls.
public struct TofuStateModule: Hashable, Sendable {
    /// `module.net.module.subnets`; empty for the root module.
    public let address: String
    /// Indices into `TofuState.resources`, in state order.
    public internal(set) var resources: [Int] = []
    /// Indices into `TofuState.modules`, sorted by address.
    public internal(set) var children: [Int] = []
    /// Resources here and in every module below.
    public internal(set) var totalCount = 0

    /// Its own call, as the tree shows it: `module.subnets`, or
    /// `module.net["a"]` for an instance of a module with `for_each`.
    public var name: String {
        let segments = TofuAddress.segments(address)
        guard segments.count >= 2 else { return address }
        return segments.suffix(2).joined(separator: ".")
    }
}

/// One of the root module's outputs, as the state holds it.
public struct TofuStateOutput: Hashable, Sendable {
    public let name: String
    /// A string as it is, anything else as tofu prints it (`["a", "b"]`);
    /// nil when the output is sensitive, so its value is never even read
    /// (ADR 0004).
    public let value: String?

    public var isSensitive: Bool { value == nil }

    /// What the state search calls outputs, as configurations refer to a
    /// module's: `output.vpc_id`.
    public static let addressPrefix = "output."
    public var address: String { Self.addressPrefix + name }

    public init(name: String, value: String?) {
        self.name = name
        self.value = value
    }
}

/// A state, indexed for the tree: resources grouped by module (Phase 10).
///
/// From `tofu show -json` it keeps the lazy `JSONDocument` and only each
/// resource's offset and address fields, so 5k resources index in one walk
/// over their objects' keys while their attributes stay unread until the
/// inspector or an `attr=value` search asks. When the JSON can't be had,
/// it is built from `tofu state list` addresses instead.
public final class TofuState: Sendable {
    public enum Source: Sendable {
        /// `tofu show -json`, with every attribute.
        case json
        /// `tofu state list`: addresses only.
        case addresses
    }

    public let source: Source
    public let document: JSONDocument?
    public let resources: [TofuStateResource]
    /// The root module first; every module's children follow it in the
    /// order the tree lists them.
    public let modules: [TofuStateModule]
    /// The root module's outputs by name; empty from `tofu state list`,
    /// which doesn't have them.
    public let outputs: [TofuStateOutput]
    /// The tofu version that wrote the JSON.
    public let tofuVersion: String?

    /// How many resources tofu manages, leaving out data sources, which it
    /// only reads.
    public var managedCount: Int { resources.count(where: { $0.parts.mode == .managed }) }

    public var root: TofuStateModule { modules[0] }
    public var isEmpty: Bool { resources.isEmpty }

    /// Indexes `tofu show -json` output. An empty state (`{"format_version":…}`
    /// with no `values`) is a state with no resources.
    public convenience init(showJSON document: JSONDocument) throws(TofuStateError) {
        let root = document.root
        guard root.kind == .object else { throw .notAState }
        var resources: [TofuStateResource] = []
        var tofuVersion: String?
        var rootModule: JSONNode?
        var outputs: [TofuStateOutput] = []
        root.forEachChild { child in
            switch child.key {
            case "terraform_version": tofuVersion = child.node.stringValue
            case "values":
                rootModule = child.node.node(atPath: ["root_module"])
                outputs = Self.outputs(child.node.node(atPath: ["outputs"]))
            default: break
            }
            return true
        }
        if let rootModule { Self.collect(rootModule, into: &resources) }
        self.init(source: .json, document: document, resources: resources, outputs: outputs, tofuVersion: tofuVersion)
    }

    /// Builds the tree from `tofu state list` output.
    public convenience init(addresses: [String]) {
        let resources = addresses.compactMap { address -> TofuStateResource? in
            guard let parts = TofuAddress(address) else { return nil }
            return TofuStateResource(address: address, parts: parts, providerName: nil, offset: nil)
        }
        self.init(source: .addresses, document: nil, resources: resources, tofuVersion: nil)
    }

    init(source: Source, document: JSONDocument?, resources: [TofuStateResource],
         outputs: [TofuStateOutput] = [], tofuVersion: String?) {
        self.source = source
        self.document = document
        self.resources = resources
        self.outputs = outputs
        self.tofuVersion = tofuVersion
        modules = Self.group(resources)
    }

    /// The resource's object in the document (address, type, values,
    /// sensitive_values, depends_on…), for the inspector.
    public func node(of resource: TofuStateResource) -> JSONNode? {
        guard let document, let offset = resource.offset else { return nil }
        return JSONNode(document: document, offset: offset)
    }

    /// The resource whose address is `address`.
    public func resource(at address: String) -> TofuStateResource? {
        resources.first { $0.address == address }
    }

    // MARK: Building

    /// Reads `values.outputs`: `{"name": {"sensitive": false, "value": …}}`.
    private static func outputs(_ node: JSONNode?) -> [TofuStateOutput] {
        var outputs: [TofuStateOutput] = []
        node?.forEachChild { child in
            guard let name = child.key else { return true }
            let isSensitive = child.node.node(atPath: ["sensitive"])?.literal == "true"
            let value = isSensitive ? nil : child.node.node(atPath: ["value"]).map(display) ?? "null"
            outputs.append(TofuStateOutput(name: name, value: value))
            return true
        }
        return outputs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A scalar as a person reads it, a list or object as tofu prints it.
    private static func display(_ node: JSONNode) -> String {
        if let scalar = node.displayValue { return scalar }
        let literal = node.literal
        return (try? TofuValue(data: Data(literal.utf8)))?.display ?? literal
    }

    /// A module object's `resources` and, recursively, its `child_modules`.
    private static func collect(_ module: JSONNode, into resources: inout [TofuStateResource]) {
        var children: [JSONNode] = []
        module.forEachChild { member in
            switch member.key {
            case "resources":
                member.node.forEachChild(decodingKeys: false) { element in
                    if let resource = resource(element.node) { resources.append(resource) }
                    return true
                }
            case "child_modules":
                member.node.forEachChild(decodingKeys: false) { element in
                    children.append(element.node)
                    return true
                }
            default: break
            }
            return true
        }
        for child in children { collect(child, into: &resources) }
    }

    /// Reads a resource object's address and provider, not its values.
    private static func resource(_ node: JSONNode) -> TofuStateResource? {
        guard node.kind == .object else { return nil }
        var address: String?
        var mode: String?
        var type: String?
        var name: String?
        var key: String?
        var provider: String?
        node.forEachChild { member in
            switch member.key {
            case "address": address = member.node.stringValue
            case "mode": mode = member.node.stringValue
            case "type": type = member.node.stringValue
            case "name": name = member.node.stringValue
            case "index": key = member.node.literal
            case "provider_name": provider = member.node.stringValue
            default: break
            }
            return true
        }
        guard let address else { return nil }
        let parts = TofuAddress(address) ?? TofuAddress(
            module: "", mode: mode == "data" ? .data : .managed,
            type: type ?? "", name: name ?? address, key: key)
        return TofuStateResource(address: address, parts: parts, providerName: provider, offset: node.offset)
    }

    /// Groups resources by module, adding the modules between that hold
    /// no resources of their own, and counts each subtree.
    private static func group(_ resources: [TofuStateResource]) -> [TofuStateModule] {
        var byAddress: [String: TofuStateModule] = ["": TofuStateModule(address: "")]
        for (index, resource) in resources.enumerated() {
            var address = resource.parts.module
            byAddress[address, default: TofuStateModule(address: address)].resources.append(index)
            while !address.isEmpty {
                byAddress[address, default: TofuStateModule(address: address)].totalCount += 1
                address = parent(of: address)
                if byAddress[address] == nil { byAddress[address] = TofuStateModule(address: address) }
            }
            byAddress[""]!.totalCount += 1
        }
        // Lay the modules out depth first, children in address order.
        var childAddresses: [String: [String]] = [:]
        for address in byAddress.keys where !address.isEmpty {
            childAddresses[parent(of: address), default: []].append(address)
        }
        var modules: [TofuStateModule] = []
        func place(_ address: String) -> Int {
            let index = modules.count
            modules.append(byAddress[address]!)
            let children = (childAddresses[address] ?? [])
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            modules[index].children = children.map(place)
            return index
        }
        _ = place("")
        return modules
    }

    /// `module.a.module.b` → `module.a`; `module.a` → empty.
    static func parent(of module: String) -> String {
        let segments = TofuAddress.segments(module)
        return segments.dropLast(2).joined(separator: ".")
    }
}

public enum TofuStateError: Error, Equatable, Sendable {
    /// The output parsed as JSON but isn't a `tofu show -json` document.
    case notAState
}

/// Splits `tofu state list` output into addresses.
public enum TofuStateList {
    public static func parse(_ output: String) -> [String] {
        TofuOutput.plain(output).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
