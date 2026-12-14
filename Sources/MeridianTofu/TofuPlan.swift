import Foundation

/// What a plan will do to one resource, read from tofu's `actions` list.
///
/// Replacement is its own action, since it is the one most worth noticing:
/// the old object is destroyed, by default before its replacement exists.
public enum TofuPlanAction: String, CaseIterable, Comparable, Sendable {
    /// `["delete", "create"]` or `["create", "delete"]`.
    case replace
    case delete
    case update
    case create
    /// A data source read during apply.
    case read
    /// Removed from state without being destroyed (OpenTofu's `removed`
    /// blocks with `destroy = false`).
    case forget
    case noop

    /// Reads tofu's `actions` array.
    public init(actions: [String]) {
        let set = Set(actions)
        if set.contains("delete") && set.contains("create") {
            self = .replace
        } else if set.contains("delete") {
            self = .delete
        } else if set.contains("create") {
            self = .create
        } else if set.contains("update") {
            self = .update
        } else if set.contains("read") {
            self = .read
        } else if set.contains("forget") {
            self = .forget
        } else {
            self = .noop
        }
    }

    /// The order of the summary and of action groups: what destroys
    /// something first, so it can't be missed.
    public static func < (lhs: TofuPlanAction, rhs: TofuPlanAction) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    /// The sign tofu's own output uses (with `±` for its `-/+`), shown with
    /// the colour so neither alone carries the meaning.
    public var symbol: String {
        switch self {
        case .create: "+"
        case .update: "~"
        case .replace: "±"
        case .delete: "−"
        case .read: "≤"
        case .forget: "⊘"
        case .noop: "·"
        }
    }

    /// "will be created", for a row's description.
    public var verb: String {
        switch self {
        case .create: "create"
        case .update: "update in place"
        case .replace: "replace"
        case .delete: "destroy"
        case .read: "read"
        case .forget: "forget"
        case .noop: "no change"
        }
    }

    /// The group heading: "Create", "Destroy".
    public var title: String {
        switch self {
        case .create: "Create"
        case .update: "Update"
        case .replace: "Replace"
        case .delete: "Destroy"
        case .read: "Read"
        case .forget: "Forget"
        case .noop: "No Change"
        }
    }

    /// Whether the action removes a real object.
    public var isDestructive: Bool {
        self == .delete || self == .replace
    }
}

/// The change to one resource or output: the values before and after,
/// what is only known after apply, what is sensitive, and for a
/// replacement the attributes that force it.
public struct TofuChange: Hashable, Sendable {
    public let actions: [String]
    public let before: TofuValue
    public let after: TofuValue
    public let afterUnknown: TofuValue
    public let beforeSensitive: TofuValue
    public let afterSensitive: TofuValue
    /// Attribute paths that make tofu replace rather than update.
    public let replacePaths: [[TofuPathComponent]]
    /// The ID being imported, for a resource an `import` block brings in.
    public let importingID: String?

    public var action: TofuPlanAction { TofuPlanAction(actions: actions) }

    /// For a replacement: whether the new object is created before the old
    /// one is destroyed (`create_before_destroy`).
    public var createsBeforeDestroying: Bool {
        actions.first == "create" && actions.contains("delete")
    }

    init(_ value: TofuValue) {
        actions = value["actions"]?.array?.compactMap(\.string) ?? []
        before = value["before"] ?? .null
        after = value["after"] ?? .null
        afterUnknown = value["after_unknown"] ?? .bool(false)
        beforeSensitive = value["before_sensitive"] ?? .bool(false)
        afterSensitive = value["after_sensitive"] ?? .bool(false)
        replacePaths = value["replace_paths"]?.array?.compactMap { path in
            path.array.map { $0.compactMap(TofuPathComponent.init) }
        } ?? []
        importingID = value["importing"]?["id"]?.string
    }

    public init(actions: [String], before: TofuValue = .null, after: TofuValue = .null,
                afterUnknown: TofuValue = .bool(false), beforeSensitive: TofuValue = .bool(false),
                afterSensitive: TofuValue = .bool(false), replacePaths: [[TofuPathComponent]] = [],
                importingID: String? = nil) {
        self.actions = actions
        self.before = before
        self.after = after
        self.afterUnknown = afterUnknown
        self.beforeSensitive = beforeSensitive
        self.afterSensitive = afterSensitive
        self.replacePaths = replacePaths
        self.importingID = importingID
    }
}

extension TofuValue {
    /// `self["key"]` for objects.
    subscript(key: String) -> TofuValue? { self[.key(key)] }
}

/// One entry of a plan's `resource_changes` or `resource_drift`.
public struct TofuResourceChange: Hashable, Identifiable, Sendable {
    /// The full address, with `deposed` objects told apart.
    public var id: String { deposed.map { address + " (deposed \($0))" } ?? address }
    public let address: String
    /// The address before a `moved` block or refactoring renamed it.
    public let previousAddress: String?
    /// `module.app.module.db`, or "" in the root module.
    public let moduleAddress: String
    public let mode: TofuAddress.Mode
    public let type: String
    public let name: String
    public let providerName: String?
    /// The deposed object's key, for leftovers of a create-before-destroy.
    public let deposed: String?
    public let change: TofuChange
    /// tofu's reason code (`replace_because_cannot_update`).
    public let actionReason: String?

    public var action: TofuPlanAction { change.action }

    init?(_ value: TofuValue) {
        guard let address = value["address"]?.string, let change = value["change"] else { return nil }
        self.address = address
        previousAddress = value["previous_address"]?.string
        moduleAddress = value["module_address"]?.string ?? ""
        mode = value["mode"]?.string == "data" ? .data : .managed
        type = value["type"]?.string ?? ""
        name = value["name"]?.string ?? ""
        providerName = value["provider_name"]?.string
        deposed = value["deposed"]?.string
        self.change = TofuChange(change)
        actionReason = value["action_reason"]?.string
    }

    /// The address inside its module (`aws_subnet.private["a"]`).
    public var localAddress: String {
        guard !moduleAddress.isEmpty, address.hasPrefix(moduleAddress + ".") else { return address }
        return String(address.dropFirst(moduleAddress.count + 1))
    }

    /// Why tofu chose the action, in words, when it said.
    public var reason: String? {
        switch actionReason {
        case "replace_because_tainted": "it is tainted"
        case "replace_because_cannot_update": "an attribute that forces replacement changed"
        case "replace_by_request": "replacement was requested (-replace)"
        case "replace_by_triggers": "replace_triggered_by changed"
        case "delete_because_no_resource_config": "it is no longer in the configuration"
        case "delete_because_no_module": "its module is no longer in the configuration"
        case "delete_because_wrong_repetition": "the resource no longer uses count or for_each that way"
        case "delete_because_count_index": "its count index is out of range"
        case "delete_because_each_key": "its for_each key is gone"
        case "delete_because_no_move_target": "the target of its moved block doesn't exist"
        case "read_because_config_unknown": "its configuration depends on values known after apply"
        case "read_because_dependency_pending": "it depends on a resource with pending changes"
        case "read_because_check_nested": "a check block reads it"
        case nil: nil
        default: actionReason?.replacingOccurrences(of: "_", with: " ")
        }
    }
}

/// A change to one of the root module's outputs.
public struct TofuOutputChange: Hashable, Identifiable, Sendable {
    public let name: String
    public let change: TofuChange
    public var id: String { name }
    public var action: TofuPlanAction { change.action }
}

/// Counts per action, as tofu's "Plan: 3 to add, 2 to change, 1 to
/// destroy" and Meridian's summary bar (`+3 ~2 ±1 −1`) give them.
public struct TofuPlanSummary: Hashable, Sendable {
    public var counts: [TofuPlanAction: Int] = [:]

    public init(_ changes: [TofuResourceChange] = []) {
        for change in changes { counts[change.action, default: 0] += 1 }
    }

    public subscript(action: TofuPlanAction) -> Int { counts[action] ?? 0 }

    /// Actions with a count, in summary order; no-op is left out.
    public var actions: [TofuPlanAction] {
        TofuPlanAction.allCases.filter { $0 != .noop && self[$0] > 0 }
    }

    /// Whether the plan changes nothing.
    public var isEmpty: Bool { actions.isEmpty }

    /// `+3 ~2 ±1 −1`, in the order create, update, replace, delete, read,
    /// forget (tofu's own reading order); "no changes" when empty.
    public var compact: String {
        guard !isEmpty else { return "no changes" }
        let order: [TofuPlanAction] = [.create, .update, .replace, .delete, .read, .forget]
        return order.filter { self[$0] > 0 }.map { "\($0.symbol)\(self[$0])" }.joined(separator: " ")
    }

    /// "3 to create, 2 to update, 1 to replace, 1 to destroy".
    public var sentence: String {
        guard !isEmpty else { return "No changes" }
        let order: [TofuPlanAction] = [.create, .update, .replace, .delete, .read, .forget]
        return order.filter { self[$0] > 0 }.map { action in
            let verb = switch action {
            case .create: "create"
            case .update: "update"
            case .replace: "replace"
            case .delete: "destroy"
            case .read: "read"
            case .forget: "forget"
            case .noop: ""
            }
            return "\(self[action]) to \(verb)"
        }.joined(separator: ", ")
    }
}

/// A saved plan as `tofu show -json <plan>` describes it (Phase 11): the
/// changes to resources and outputs, and the drift tofu found while
/// refreshing (objects changed outside OpenTofu).
public struct TofuPlan: Sendable {
    public let formatVersion: String
    public let tofuVersion: String?
    /// Every resource change, no-ops included, in tofu's order.
    public let resourceChanges: [TofuResourceChange]
    public let outputChanges: [TofuOutputChange]
    /// `resource_drift`: what changed outside OpenTofu since the last apply.
    public let drift: [TofuResourceChange]
    /// The plan stopped on an error; what it lists is incomplete.
    public let errored: Bool

    public enum ParseError: Error, Equatable {
        case notJSON
        case notAPlan
    }

    public init(data: Data) throws {
        guard let value = try? TofuValue(data: data) else { throw ParseError.notJSON }
        try self.init(value)
    }

    public init(_ value: TofuValue) throws {
        guard let version = value["format_version"]?.string else { throw ParseError.notAPlan }
        formatVersion = version
        tofuVersion = value["terraform_version"]?.string
        resourceChanges = value["resource_changes"]?.array?.compactMap(TofuResourceChange.init) ?? []
        drift = value["resource_drift"]?.array?.compactMap(TofuResourceChange.init) ?? []
        outputChanges = (value["output_changes"]?.object ?? [:]).keys.sorted().compactMap { name in
            value["output_changes"]?[name].map { TofuOutputChange(name: name, change: TofuChange($0)) }
        }
        errored = value["errored"] == .bool(true)
    }

    public var summary: TofuPlanSummary { TofuPlanSummary(resourceChanges) }

    /// Changes that do something (no-ops hidden).
    public var actionable: [TofuResourceChange] {
        resourceChanges.filter { $0.action != .noop }
    }

    /// Outputs whose value changes.
    public var changedOutputs: [TofuOutputChange] {
        outputChanges.filter { $0.action != .noop }
    }

    /// Whether there is anything to look at: changes, outputs or drift.
    public var hasChanges: Bool {
        !actionable.isEmpty || !changedOutputs.isEmpty || !drift.isEmpty
    }

    // MARK: Grouping

    /// How the plan view groups resources.
    public enum Grouping: String, CaseIterable, Sendable {
        case module
        case action
    }

    /// A heading and its resources.
    public struct Group: Identifiable, Hashable, Sendable {
        /// The module address ("" for the root module) or the action's raw value.
        public let id: String
        public let title: String
        /// For action groups, the action.
        public let action: TofuPlanAction?
        public let changes: [TofuResourceChange]
    }

    /// The actionable changes in groups. By module: the root module first,
    /// then modules by address, each listing destructive changes first. By
    /// action: replace, destroy, update, create, read, forget, each by
    /// address.
    public func groups(by grouping: Grouping) -> [Group] {
        Self.groups(actionable, by: grouping)
    }

    public static func groups(_ changes: [TofuResourceChange], by grouping: Grouping) -> [Group] {
        switch grouping {
        case .module:
            let byModule = Dictionary(grouping: changes, by: \.moduleAddress)
            return byModule.keys.sorted { lhs, rhs in
                lhs.isEmpty != rhs.isEmpty ? lhs.isEmpty : lhs.localizedStandardCompare(rhs) == .orderedAscending
            }.map { module in
                let sorted = byModule[module]!.sorted { lhs, rhs in
                    lhs.action != rhs.action ? lhs.action < rhs.action
                        : lhs.address.localizedStandardCompare(rhs.address) == .orderedAscending
                }
                return Group(id: module, title: module.isEmpty ? "Root module" : module, action: nil, changes: sorted)
            }
        case .action:
            let byAction = Dictionary(grouping: changes, by: \.action)
            return byAction.keys.sorted().map { action in
                let sorted = byAction[action]!.sorted {
                    $0.address.localizedStandardCompare($1.address) == .orderedAscending
                }
                return Group(id: action.rawValue, title: action.title, action: action, changes: sorted)
            }
        }
    }
}
