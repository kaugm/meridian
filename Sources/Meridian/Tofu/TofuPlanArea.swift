import AppKit
import MeridianCore
import MeridianTofu
import SwiftUI

/// A plan in the editor area (Phase 11, ADR 0029), where a diff or a
/// resource shows. While `tofu plan` runs, and when it fails, it shows
/// tofu's output (`TofuPlanOutput`, ADR 0046); once the plan is ready, the
/// structured plan takes its place: a summary bar (`+3 ~2 ±1 −1`, colour
/// and sign), the changes grouped by module or by action with outputs and
/// drift in their own sections, and the chosen change's attributes as
/// before → after. Destroys and replacements are tinted, labelled and
/// listed first in each group, so they can't be missed. Sensitive values
/// are masked until revealed one by one. The header holds the hand-off:
/// Save Plan… and Copy Apply Command (once saved); there is no apply.
struct TofuPlanArea: View {
    let session: TofuPlanSession
    let tofu: TofuStore

    @State private var grouping = TofuPlan.Grouping.module
    @State private var selection: TofuPlanItem?
    @Environment(\.editorInsets) private var insets

    /// The list's width, without the area's leading inset.
    private static let listWidth: CGFloat = 318

    /// The plan to show, unless its output shows instead.
    private var shownPlan: TofuPlan? {
        session.phase == .ready && !session.showsOutput ? session.plan : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: PaneStyle.divider).editorInset()
            if let plan = shownPlan {
                changes(plan)
            } else {
                TofuPlanOutput(session: session, tofu: tofu)
            }
        }
        .background(PaneStyle.background)
    }

    private func changes(_ plan: TofuPlan) -> some View {
        VStack(spacing: 0) {
            TofuPlanSummaryBar(plan: plan, request: session.request)
            Hairline(color: PaneStyle.divider).editorInset()
            if plan.hasChanges {
                HStack(spacing: 0) {
                    TofuPlanList(plan: plan, grouping: $grouping, selection: $selection)
                        .frame(width: Self.listWidth + insets.leading)
                    Rectangle().fill(PaneStyle.divider).frame(width: 1)
                    detail(plan)
                }
            } else {
                ContentUnavailableView {
                    Label("No Changes", systemImage: "checkmark.circle")
                } description: {
                    Text("The infrastructure matches the configuration in “\(session.workspace)”.")
                }
            }
        }
        .onAppear { if selection == nil { selection = Self.firstItem(plan, grouping) } }
    }

    private var header: some View {
        HStack(spacing: 8) {
            ModeGlyph.tofu.icon(size: 12).foregroundStyle(.secondary)
            Text("Plan").font(PaneStyle.chromeFont(size: 12))
            Text("\(session.root.displayName) · \(session.workspace)")
                .font(PaneStyle.chromeFont(size: 11))
                .foregroundStyle(session.viewsWorkspace ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if session.isRunning {
                Button("Cancel Plan") { session.cancel() }
                    .disabled(session.isStopping)
                    .help("Stops tofu plan as Control-C would")
            } else {
                if shownPlan != nil { handOff } else { outputActions }
                Button { tofu.beginPlan(session.root) } label: { Image(systemName: "arrow.clockwise") }
                    .help("Plan Again…")
            }
            Button { tofu.closePlanView() } label: { Image(systemName: "xmark") }
                .help(session.isRunning ? "Close; the plan keeps running, and the OpenTofu pane shows it" : "Close Plan")
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.borderless)
        .editorInset()
        .frame(height: 30)
    }

    /// The finished plan's buttons.
    @ViewBuilder private var handOff: some View {
        if let saved = session.savedURL {
            Text(saved.lastPathComponent)
                .font(PaneStyle.chromeFont(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .help(saved.path)
        }
        Button("Save Plan…") { session.save(in: tofu.window) }
            .help("Copy the plan file to a folder you choose")
        Button("Copy Apply Command") { session.copyApplyCommand() }
            .disabled(session.applyCommand == nil)
            .help(session.applyCommand.map { "Copies: \($0)" }
                  ?? "Save the plan first: the command applies the saved file")
        Button { session.showsOutput = true } label: { Image(systemName: "text.alignleft") }
            .help("Show tofu’s Output")
    }

    /// The output's buttons, once tofu has ended.
    @ViewBuilder private var outputActions: some View {
        Button("Copy Output") { tofu.copy(session.plainOutput) }
        if session.phase == .ready {
            Button("Show Changes") { session.showsOutput = false }
                .help("Back to the plan’s changes")
        } else {
            Button("Retry") { session.run() }
                .help("Run tofu plan again with the same options")
        }
    }

    @ViewBuilder private func detail(_ plan: TofuPlan) -> some View {
        switch selection {
        case .resource(let id, let drift):
            if let change = (drift ? plan.drift : plan.resourceChanges).first(where: { $0.id == id }) {
                TofuChangeDetail(title: change.address, subtitle: Self.subtitle(change, drift: drift),
                                 action: change.action, change: change.change, isDrift: drift,
                                 notes: Self.notes(change))
                    .id(item: selection)
            }
        case .output(let name):
            if let output = plan.outputChanges.first(where: { $0.name == name }) {
                TofuChangeDetail(title: "output.\(name)", subtitle: "Output · \(output.action.verb)",
                                 action: output.action, change: output.change, isDrift: false, notes: [])
                    .id(item: selection)
            }
        case nil:
            ContentUnavailableView("Choose a Change", systemImage: "cube")
        }
    }

    static func firstItem(_ plan: TofuPlan, _ grouping: TofuPlan.Grouping) -> TofuPlanItem? {
        if let first = plan.groups(by: grouping).first?.changes.first { return .resource(first.id, drift: false) }
        if let output = plan.changedOutputs.first { return .output(output.name) }
        if let drift = plan.drift.first { return .resource(drift.id, drift: true) }
        return nil
    }

    static func subtitle(_ change: TofuResourceChange, drift: Bool) -> String {
        let kind = change.mode == .data ? "data source \(change.type)" : change.type
        if drift { return "\(kind) · changed outside OpenTofu" }
        return "\(kind) · \(change.action.verb)"
    }

    /// Why, and how: the reason tofu gave, the order of a replacement, a
    /// move or an import.
    static func notes(_ change: TofuResourceChange) -> [String] {
        var notes: [String] = []
        if let reason = change.reason { notes.append("Because \(reason).") }
        if change.action == .replace {
            notes.append(change.change.createsBeforeDestroying
                         ? "The replacement is created before the old object is destroyed."
                         : "The old object is destroyed before its replacement is created.")
        }
        if let previous = change.previousAddress { notes.append("Moved from \(previous).") }
        if let id = change.change.importingID { notes.append("Imported from ID \(id).") }
        if let deposed = change.deposed { notes.append("A deposed object (\(deposed)) left by an earlier replacement.") }
        return notes
    }
}

/// What the list's selection points at.
enum TofuPlanItem: Hashable {
    case resource(String, drift: Bool)
    case output(String)
}

private extension View {
    /// Resets a detail's state (revealed values, unchanged rows) when the
    /// selection changes.
    func id(item: TofuPlanItem?) -> some View { id(item) }
}

// MARK: - Summary bar

/// `+3 create  ~2 update  ±1 replace  −1 destroy`, each in its colour,
/// with a warning when the plan destroys anything, and the outputs and
/// drift counts.
private struct TofuPlanSummaryBar: View {
    let plan: TofuPlan
    let request: TofuPlanRequest

    var body: some View {
        let summary = plan.summary
        HStack(spacing: 14) {
            if summary.isEmpty {
                Text("No resource changes").foregroundStyle(.secondary)
            }
            ForEach(summary.actions.sorted { order($0) < order($1) }, id: \.self) { action in
                HStack(spacing: 4) {
                    Text("\(action.symbol)\(summary[action])")
                        .fontWeight(.semibold)
                        .foregroundStyle(TofuPlanStyle.color(for: action))
                    Text(action.verb == "update in place" ? "update" : action.verb).foregroundStyle(.secondary)
                }
                .help("\(summary[action]) to \(action.verb)")
            }
            if !plan.changedOutputs.isEmpty {
                Text("\(plan.changedOutputs.count) \(plan.changedOutputs.count == 1 ? "output" : "outputs")")
                    .foregroundStyle(.secondary)
            }
            if !plan.drift.isEmpty {
                Text("\(plan.drift.count) drifted").foregroundStyle(PaneStyle.orange)
                    .help("Objects changed outside OpenTofu since the last apply")
            }
            Spacer(minLength: 8)
            if plan.errored {
                Label("Plan stopped on an error; this is incomplete", systemImage: "xmark.octagon.fill")
                    .foregroundStyle(Color(nsColor: Ayu.error.color))
            } else if summary[.delete] + summary[.replace] > 0 {
                Label(destroyWarning(summary), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(nsColor: Ayu.error.color))
                    .fontWeight(.semibold)
            }
        }
        .font(PaneStyle.chromeFont(size: 12))
        .lineLimit(1)
        .editorInset()
        .frame(height: 30)
        .background(summary[.delete] + summary[.replace] > 0 && !plan.errored
                    ? Color(nsColor: Ayu.error.color).opacity(0.07) : .clear)
    }

    /// Create, update, replace, destroy, read, forget: tofu's reading order.
    private func order(_ action: TofuPlanAction) -> Int {
        [.create, .update, .replace, .delete, .read, .forget].firstIndex(of: action) ?? 9
    }

    private func destroyWarning(_ summary: TofuPlanSummary) -> String {
        var parts: [String] = []
        if summary[.delete] > 0 { parts.append("destroys \(summary[.delete])") }
        if summary[.replace] > 0 { parts.append("replaces \(summary[.replace])") }
        return (request.destroy ? "Destroy plan: " : "") + parts.joined(separator: ", ")
    }
}

// MARK: - List

/// The changes, grouped by module or by action, then outputs and drift.
private struct TofuPlanList: View {
    let plan: TofuPlan
    @Binding var grouping: TofuPlan.Grouping
    @Binding var selection: TofuPlanItem?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Group by", selection: $grouping) {
                Text("By Module").tag(TofuPlan.Grouping.module)
                Text("By Action").tag(TofuPlan.Grouping.action)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.trailing, 10)
            .editorInset(.leading)
            .frame(height: 30)
            Hairline(color: PaneStyle.divider).editorInset(.leading)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(plan.groups(by: grouping)) { group in
                            SectionHeader(title: group.title, count: group.changes.count,
                                          color: group.action.map(TofuPlanStyle.color(for:)))
                            ForEach(group.changes) { change in
                                row(.resource(change.id, drift: false), action: change.action,
                                    label: grouping == .module ? change.localAddress : change.address,
                                    help: change.address)
                            }
                        }
                        if !plan.changedOutputs.isEmpty {
                            SectionHeader(title: "Outputs", count: plan.changedOutputs.count, color: nil)
                            ForEach(plan.changedOutputs) { output in
                                row(.output(output.name), action: output.action, label: output.name,
                                    help: "output \(output.name)")
                            }
                        }
                        if !plan.drift.isEmpty {
                            SectionHeader(title: "Changed Outside OpenTofu", count: plan.drift.count, color: nil)
                            ForEach(plan.drift) { change in
                                row(.resource(change.id, drift: true), action: change.action, label: change.address,
                                    help: "\(change.address) changed outside OpenTofu")
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .onChange(of: selection) { _, item in
                    if let item { proxy.scrollTo(item) }
                }
            }
        }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .focusable()
        .focusEffectDisabled()
    }

    private func row(_ item: TofuPlanItem, action: TofuPlanAction, label: String, help: String) -> some View {
        TofuPlanRow(action: action, label: label, isSelected: selection == item) { selection = item }
            .help(help)
            .id(item)
    }

    /// Every item in list order, for the arrow keys.
    private var items: [TofuPlanItem] {
        plan.groups(by: grouping).flatMap { $0.changes.map { TofuPlanItem.resource($0.id, drift: false) } }
            + plan.changedOutputs.map { .output($0.name) }
            + plan.drift.map { .resource($0.id, drift: true) }
    }

    private func move(_ offset: Int) -> KeyPress.Result {
        let items = items
        guard !items.isEmpty else { return .ignored }
        let index = selection.flatMap(items.firstIndex(of:)) ?? (offset > 0 ? -1 : items.count)
        selection = items[min(max(index + offset, 0), items.count - 1)]
        return .handled
    }
}

private struct SectionHeader: View {
    let title: String
    let count: Int
    let color: Color?

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(color ?? .secondary).fontWeight(.semibold)
            Text("\(count)").foregroundStyle(.tertiary).monospacedDigit()
            Spacer()
        }
        .font(PaneStyle.chromeFont(size: 11))
        .padding(.trailing, 12)
        .editorInset(.leading)
        .padding(.top, 8)
        .frame(height: 26, alignment: .bottom)
    }
}

/// One change: its sign in its colour, its address, and for destroys and
/// replacements a label and a tinted row.
private struct TofuPlanRow: View {
    let action: TofuPlanAction
    let label: String
    let isSelected: Bool
    let choose: () -> Void

    @State private var hovering = false
    @Environment(\.editorInsets) private var insets

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 6) {
                Text(action.symbol)
                    .fontWeight(.bold)
                    .foregroundStyle(TofuPlanStyle.color(for: action))
                    .frame(width: 14)
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .fontWeight(action.isDestructive ? .semibold : .regular)
                Spacer(minLength: 4)
                if action.isDestructive {
                    Text(action == .replace ? "replace" : "destroy")
                        .font(PaneStyle.chromeFont(size: 10, weight: .semibold))
                        .foregroundStyle(TofuPlanStyle.color(for: action))
                }
            }
            .font(PaneStyle.chromeFont(size: 11.5))
            .padding(.trailing, 12)
            .editorInset(.leading)
            .frame(height: 22)
            .background(background)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var background: some View {
        Group {
            if isSelected {
                RoundedRectangle(cornerRadius: 3).fill(PaneStyle.selectedTab)
                    .padding(.leading, max(0, insets.leading - 8))
                    .padding(.trailing, 4)
            } else if action.isDestructive {
                TofuPlanStyle.color(for: action).opacity(hovering ? 0.14 : 0.08)
            } else if hovering {
                PaneStyle.hover
            } else {
                Color.clear
            }
        }
    }
}

// MARK: - Detail

/// One change's attributes, before → after, in the diff view's colours:
/// removed in red, added in green, changed with both, unknown values as
/// "(known after apply)", sensitive ones masked until revealed, and
/// attributes that force a replacement marked.
private struct TofuChangeDetail: View {
    let title: String
    let subtitle: String
    let action: TofuPlanAction
    let change: TofuChange
    let isDrift: Bool
    let notes: [String]

    @State private var showsUnchanged = false
    @State private var revealed: Set<[TofuPathComponent]> = []

    var body: some View {
        let diff = TofuAttributeDiff(change)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                Hairline(color: PaneStyle.divider).editorInset(.trailing)
                let rows = showsUnchanged ? diff.rows : diff.changed
                if rows.isEmpty {
                    Text(action == .delete ? "Every attribute is removed with the object."
                                           : "No attribute changes.")
                        .foregroundStyle(.secondary)
                        .padding(12)
                }
                ForEach(rows) { row in
                    TofuAttributeRow(row: row, title: title, isRevealed: revealed.contains(row.path)) {
                        if revealed.contains(row.path) { revealed.remove(row.path) } else { revealed.insert(row.path) }
                    }
                }
                if diff.unchangedCount > 0 {
                    Button(showsUnchanged ? "Hide unchanged attributes"
                                          : "Show \(diff.unchangedCount) unchanged attribute\(diff.unchangedCount == 1 ? "" : "s")") {
                        showsUnchanged.toggle()
                    }
                    .buttonStyle(.link)
                    .font(PaneStyle.chromeFont(size: 11))
                    .padding(12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(action.symbol)
                    .font(PaneStyle.chromeFont(size: 14, weight: .bold))
                    .foregroundStyle(TofuPlanStyle.color(for: action))
                Text(title)
                    .font(PaneStyle.chromeFont(size: 13, weight: .semibold))
                    .textSelection(.enabled)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(title, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .help("Copy Address")
            }
            Text(subtitle)
                .font(PaneStyle.chromeFont(size: 11))
                .foregroundStyle(action.isDestructive && !isDrift ? TofuPlanStyle.color(for: action) : .secondary)
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(PaneStyle.chromeFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 12)
        .padding(.vertical, 12)
        .editorInset(.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(action.isDestructive && !isDrift ? TofuPlanStyle.color(for: action).opacity(0.08) : .clear)
    }
}

/// One attribute: its name, then the old value and the new one.
private struct TofuAttributeRow: View {
    let row: TofuAttributeDiff.Row
    let title: String
    let isRevealed: Bool
    let toggleReveal: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(sign)
                .fontWeight(.bold)
                .foregroundStyle(signColor)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.name.isEmpty ? "value" : row.name).fontWeight(.medium)
                    if row.forcesReplacement {
                        Text("forces replacement")
                            .font(PaneStyle.chromeFont(size: 10, weight: .semibold))
                            .foregroundStyle(PaneStyle.orange)
                    }
                    if row.isSensitive {
                        Button(isRevealed ? "Hide" : "Reveal", action: toggleReveal)
                            .buttonStyle(.link)
                            .font(PaneStyle.chromeFont(size: 10))
                            .help(isRevealed ? "Mask this value again" : "Show this sensitive value")
                    }
                }
                values
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.leading, 8)
        .padding(.vertical, 4)
        .editorInset(.trailing)
        .background(wash)
        .textSelection(.enabled)
    }

    @ViewBuilder private var values: some View {
        switch row.kind {
        case .added:
            value(row.after, sensitive: row.afterSensitive, unknown: row.afterUnknown)
                .foregroundStyle(Color(nsColor: GitStyle.added))
        case .removed:
            value(row.before, sensitive: row.beforeSensitive, unknown: false)
                .foregroundStyle(Color(nsColor: GitStyle.removed))
                .strikethrough(!row.beforeSensitive || isRevealed, color: Color(nsColor: GitStyle.removed).opacity(0.6))
        case .changed:
            VStack(alignment: .leading, spacing: 1) {
                value(row.before, sensitive: row.beforeSensitive, unknown: false)
                    .foregroundStyle(Color(nsColor: GitStyle.removed))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("→").foregroundStyle(.tertiary)
                    value(row.after, sensitive: row.afterSensitive, unknown: row.afterUnknown)
                        .foregroundStyle(Color(nsColor: GitStyle.added))
                }
            }
        case .unchanged:
            value(row.after ?? row.before, sensitive: row.isSensitive, unknown: false)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func value(_ value: TofuValue?, sensitive: Bool, unknown: Bool) -> some View {
        if unknown {
            Text("(known after apply)").italic().foregroundStyle(.secondary)
        } else if sensitive && !isRevealed {
            Text("(sensitive value)").italic().foregroundStyle(.secondary)
        } else {
            Text(value?.display ?? "null").fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sign: String {
        switch row.kind {
        case .added: "+"
        case .removed: "−"
        case .changed: "~"
        case .unchanged: " "
        }
    }

    private var signColor: Color {
        switch row.kind {
        case .added: Color(nsColor: GitStyle.added)
        case .removed: Color(nsColor: GitStyle.removed)
        case .changed: Color(nsColor: GitStyle.modified)
        case .unchanged: .secondary
        }
    }

    /// The diff view's washes: green for new, red for removed.
    private var wash: Color {
        switch row.kind {
        case .added: Color(nsColor: GitStyle.added).opacity(0.10)
        case .removed: Color(nsColor: GitStyle.removed).opacity(0.10)
        case .changed: row.forcesReplacement ? PaneStyle.orange.opacity(0.08) : .clear
        case .unchanged: .clear
        }
    }
}
