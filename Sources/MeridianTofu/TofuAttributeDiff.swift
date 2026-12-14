import Foundation

/// A change's attributes as rows of before → after, for the plan view's
/// detail pane (Phase 11).
///
/// Objects are walked down to their leaves, so a changed tag reads as
/// `tags.env  "dev" → "prod"` rather than two whole maps. Lists of plain
/// values stay one row (`ports  [80, 443] → [443]`), which reads better
/// than index-by-index changes; lists of objects are walked by index.
/// Values tofu only knows after apply show as such, sensitive values are
/// flagged so the view masks them, and attributes in `replace_paths` are
/// marked as forcing replacement.
public struct TofuAttributeDiff: Sendable {
    /// One attribute.
    public struct Row: Hashable, Identifiable, Sendable {
        public enum Kind: Hashable, Sendable {
            case added
            case removed
            case changed
            case unchanged
        }

        public let path: [TofuPathComponent]
        public let kind: Kind
        /// The old value; nil when the attribute is new.
        public let before: TofuValue?
        /// The new value; nil when removed or only known after apply.
        public let after: TofuValue?
        /// The new value is "(known after apply)".
        public let afterUnknown: Bool
        public let beforeSensitive: Bool
        public let afterSensitive: Bool
        /// Changing this attribute is why the resource is replaced.
        public let forcesReplacement: Bool

        public var id: [TofuPathComponent] { path }
        /// `tags.env`, `rule[0].cidr`.
        public var name: String { TofuPathComponent.display(path) }
        /// Whether either side is sensitive, so the row hides its values.
        public var isSensitive: Bool { beforeSensitive || afterSensitive }
    }

    public let rows: [Row]

    /// Rows that change something.
    public var changed: [Row] { rows.filter { $0.kind != .unchanged } }
    public var unchangedCount: Int { rows.count { $0.kind == .unchanged } }

    public init(_ change: TofuChange) {
        var rows: [Row] = []
        Self.walk([], before: change.before, after: change.after, unknown: change.afterUnknown,
                  beforeSensitive: change.beforeSensitive, afterSensitive: change.afterSensitive,
                  replacePaths: change.replacePaths, into: &rows)
        self.rows = rows
    }

    // MARK: Walking

    private static func walk(_ path: [TofuPathComponent], before: TofuValue?, after: TofuValue?,
                             unknown: TofuValue?, beforeSensitive: TofuValue?, afterSensitive: TofuValue?,
                             replacePaths: [[TofuPathComponent]], into rows: inout [Row]) {
        let isUnknown = unknown == .bool(true)
        let hidesBefore = beforeSensitive == .bool(true)
        let hidesAfter = afterSensitive == .bool(true)

        // Walk into containers of the same kind whose values are visible.
        if !isUnknown, !hidesBefore, !hidesAfter, let children = children(before, after, unknown, isTop: path.isEmpty) {
            for component in children {
                walk(path + [component], before: before?[component], after: after?[component],
                     unknown: unknown?.mask(below: component),
                     beforeSensitive: beforeSensitive?.mask(below: component),
                     afterSensitive: afterSensitive?.mask(below: component),
                     replacePaths: replacePaths, into: &rows)
            }
            return
        }

        let old = before.flatMap { $0.isNull ? nil : $0 }
        let new = isUnknown ? nil : after.flatMap { $0.isNull ? nil : $0 }
        // Absent on both sides: tofu doesn't list unset attributes.
        if old == nil && new == nil && !isUnknown { return }
        let kind: Row.Kind = if old == nil {
            .added
        } else if new == nil && !isUnknown {
            .removed
        } else if !isUnknown && old == new {
            .unchanged
        } else {
            .changed
        }
        let forces = replacePaths.contains { replace in
            replace.starts(with: path) || path.starts(with: replace)
        }
        rows.append(Row(path: path, kind: kind, before: old, after: new, afterUnknown: isUnknown,
                        beforeSensitive: hidesBefore || (old != nil && (beforeSensitive?.marksAnything ?? false)),
                        afterSensitive: hidesAfter || (new != nil && (afterSensitive?.marksAnything ?? false)),
                        forcesReplacement: forces && kind != .unchanged))
    }

    /// The children to walk, or nil when the pair is shown as one row:
    /// different kinds, plain values, or lists of plain values. Keys come
    /// sorted. A resource that is created or destroyed walks its top
    /// level, so each attribute gets a row; deeper down, a block or list
    /// element that appears or goes is one row (`rules[1]`).
    private static func children(_ before: TofuValue?, _ after: TofuValue?, _ unknown: TofuValue?,
                                 isTop: Bool) -> [TofuPathComponent]? {
        let old = before.flatMap { $0.isNull ? nil : $0 }
        let new = after.flatMap { $0.isNull ? nil : $0 }
        switch (old, new) {
        case (nil, nil):
            // A new resource whose whole value is unknown except a few
            // attributes: walk the unknown mask.
            guard let mask = unknown?.object else { return nil }
            return mask.keys.sorted().map { .key($0) }
        case (.object(let lhs)?, .object(let rhs)?):
            return Set(lhs.keys).union(rhs.keys).union(unknownKeys(unknown)).sorted().map { .key($0) }
        case (.object(let lhs)?, nil) where isTop:
            return lhs.keys.sorted().map { .key($0) }
        case (nil, .object(let rhs)?) where isTop || unknown?.object.map({ !$0.isEmpty }) == true:
            return Set(rhs.keys).union(unknownKeys(unknown)).sorted().map { .key($0) }
        case (.array(let lhs)?, .array(let rhs)?) where containsObjects(lhs) || containsObjects(rhs):
            return (0..<max(lhs.count, rhs.count, unknown?.array?.count ?? 0)).map { .index($0) }
        case (.array(let lhs)?, nil) where isTop && containsObjects(lhs):
            return lhs.indices.map { .index($0) }
        case (nil, .array(let rhs)?) where isTop && containsObjects(rhs):
            return (0..<max(rhs.count, unknown?.array?.count ?? 0)).map { .index($0) }
        default:
            return nil
        }
    }

    /// Attributes the unknown mask names, which may be absent from `after`.
    private static func unknownKeys(_ unknown: TofuValue?) -> [String] {
        unknown?.object.map { Array($0.keys) } ?? []
    }

    private static func containsObjects(_ array: [TofuValue]) -> Bool {
        array.contains { $0.isContainer }
    }
}
