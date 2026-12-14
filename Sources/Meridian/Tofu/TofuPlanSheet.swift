import AppKit
import MeridianCore
import MeridianTofu
import SwiftUI

// MARK: Colours

/// The plan's colours and signs: ayu's version-control colours, as the
/// diff view uses them, with replacement in the keyword orange so it
/// stands apart from both update and destroy. Every action also has its
/// sign (`TofuPlanAction.symbol`), so none is told apart by colour alone.
enum TofuPlanStyle {
    static func color(for action: TofuPlanAction) -> Color {
        switch action {
        case .create: Color(nsColor: GitStyle.added)
        case .update: Color(nsColor: GitStyle.modified)
        case .replace: PaneStyle.orange
        case .delete: Color(nsColor: Ayu.error.color)
        case .read, .forget, .noop: .secondary
        }
    }

    /// An ANSI palette index as a colour: the terminal's ayu palette for
    /// the 16 named colours, the xterm cube for the rest.
    static func color(ansi index: Int) -> Color {
        if index < Ayu.ansi.count { return Color(nsColor: Ayu.ansi[index].color) }
        if index >= 232 {
            let level = Double(8 + (index - 232) * 10) / 255
            return Color(red: level, green: level, blue: level)
        }
        let cube = index - 16
        func level(_ value: Int) -> Double { value == 0 ? 0 : Double(55 + value * 40) / 255 }
        return Color(red: level(cube / 36), green: level(cube / 6 % 6), blue: level(cube % 6))
    }
}

// MARK: - Popup

/// The Plan popup (Phase 11, ADR 0029): the plan's options, then tofu's
/// output as it runs, in its colours, with Cancel. It is a
/// `StatusMenuPopup` above the status bar at the side pane's edge, like
/// the status bar's popups, not a sheet. A plan that finishes closes it
/// and opens the plan view in the editor area; closing it while the plan
/// runs (Escape, a click outside, Run in Background) leaves the plan
/// running, and the OpenTofu pane shows it.
@MainActor
enum TofuPlanPopup {
    static let id = "tofu-plan"
    static let size = NSSize(width: 760, height: 540)

    /// Opens or closes the popup to match `TofuStore.isPlanSheetPresented`.
    static func update(shown: Bool, project: ProjectModel) {
        guard shown else {
            StatusMenuPopup.dismiss(id: id)
            return
        }
        guard let window = project.window else {
            project.tofu.isPlanSheetPresented = false
            return
        }
        let tofu = project.tofu
        StatusMenuPopup.present(id: id, in: window, size: size,
                                onClose: { tofu.isPlanSheetPresented = false }) {
            TofuPlanSheet(tofu: tofu)
        }
    }
}

/// The popup's content: the window's current plan session, which a new
/// Plan… replaces while the popup is open.
struct TofuPlanSheet: View {
    let tofu: TofuStore

    var body: some View {
        if let session = tofu.planSession {
            if session.phase == .configuring {
                TofuPlanOptionsForm(session: session, tofu: tofu)
            } else {
                TofuPlanOutputView(session: session, tofu: tofu)
            }
        }
    }
}

/// The plan's options. The workspace isn't chosen here: it is the window's
/// for the root (the OpenTofu pane's workspace line), so a plan never
/// switches the folder's workspace. Laid out as the status bar popups
/// are: a header, sections under secondary headings divided by
/// hairlines, and plain buttons at the foot.
private struct TofuPlanOptionsForm: View {
    @Bindable var session: TofuPlanSession
    let tofu: TofuStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TofuPlanHeader(title: "Plan · \(session.root.displayName)")
            Hairline(color: PaneStyle.divider)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Runs tofu plan and saves the plan in a private folder for this window. "
                         + "Meridian never applies it.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    section("Root") {
                        if tofu.roots.count > 1 {
                            ForEach(tofu.roots) { root in
                                choice(root.displayName, isOn: session.root == root) { session.root = root }
                            }
                        } else {
                            row("Root module", value: session.root.displayName)
                        }
                        row("Workspace", value: session.workspace,
                            note: session.viewsWorkspace ? "viewed in this window" : nil,
                            highlighted: session.viewsWorkspace)
                            .help("The workspace this window uses for the root; change it in the OpenTofu pane.")
                    }
                    section("Mode") {
                        Toggle("Refresh only", isOn: $session.refreshOnly)
                            .toggleStyle(.checkbox)
                            .frame(height: 22)
                        Toggle("Destroy", isOn: $session.destroy)
                            .toggleStyle(.checkbox)
                            .frame(height: 22)
                        if session.destroy {
                            Label("Plans to destroy every resource in “\(session.workspace)”.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color(nsColor: Ayu.error.color))
                                .frame(minHeight: 22)
                        }
                    }
                    section("Targets") {
                        TextEditor(text: $session.targetsText)
                            .font(.system(size: 12, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(4)
                            .frame(height: 58)
                            .background(RoundedRectangle(cornerRadius: 3).fill(PaneStyle.hover))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(PaneStyle.separator, lineWidth: 1))
                        Text("One resource or module address per line (-target). Leave empty to plan everything.")
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                    if !session.varFiles.isEmpty {
                        section("Variable files") {
                            ForEach(session.varFiles) { file in
                                Toggle(isOn: Binding(
                                    get: { file.isAutomatic || session.chosenVarFiles.contains(file.path) },
                                    set: { on in
                                        if on { session.chosenVarFiles.insert(file.path) }
                                        else { session.chosenVarFiles.remove(file.path) }
                                    })) {
                                    HStack {
                                        Text(file.path)
                                        if file.isAutomatic { Text("loaded automatically").foregroundStyle(.tertiary) }
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .frame(height: 22)
                                .disabled(file.isAutomatic)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Hairline(color: PaneStyle.divider)
            HStack(spacing: 6) {
                if let problem = session.draft.problem {
                    Text(problem).foregroundStyle(Color(nsColor: Ayu.error.color)).lineLimit(2)
                }
                Spacer()
                Button("Cancel") { tofu.isPlanSheetPresented = false }
                    .buttonStyle(PopupButtonStyle())
                Button(session.destroy ? "Plan Destroy" : "Plan") { session.run() }
                    .buttonStyle(PopupButtonStyle(isProminent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.draft.problem != nil)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
        }
    }

    /// A group of options under a secondary heading, after a hairline.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneStyle.divider.frame(height: 1).padding(.horizontal, 4)
            Text(title)
                .foregroundStyle(.secondary)
                .frame(height: 24, alignment: .leading)
            content()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    /// A label and its value, as an info row in a status bar popup.
    private func row(_ label: String, value: String, note: String? = nil, highlighted: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Text(value).foregroundStyle(highlighted ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(PaneStyle.text))
            if let note { Text(note).foregroundStyle(.tertiary) }
            Spacer(minLength: 0)
        }
        .frame(height: 22)
    }

    /// A choice with the menus' checkmark column.
    private func choice(_ title: String, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                    .opacity(isOn ? 1 : 0)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PopupButtonStyle())
    }
}

/// The popup's title row: the OpenTofu glyph and what is being planned.
private struct TofuPlanHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            ModeGlyph.tofu.icon(size: 12).foregroundStyle(.secondary)
            Text(title).lineLimit(1)
            trailing()
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
    }
}

extension TofuPlanHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// tofu's output while the plan runs, and how it ended.
private struct TofuPlanOutputView: View {
    let session: TofuPlanSession
    let tofu: TofuStore

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: PaneStyle.divider)
            TofuPlanOutputLines(session: session)
            Hairline(color: PaneStyle.divider)
            footer
        }
    }

    private var header: some View {
        TofuPlanHeader(title: "Plan · \(session.root.displayName) · \(session.workspace)") {
            if !session.request.description.isEmpty {
                Text(session.request.description)
                    .foregroundStyle(session.request.destroy ? Color(nsColor: Ayu.error.color) : .secondary)
                    .lineLimit(1)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            status
            Spacer()
            if session.needsInit {
                Button("Run tofu init…") {
                    tofu.isPlanSheetPresented = false
                    tofu.confirmInit(session.root)
                }
            }
            if session.isRunning {
                Button("Run in Background") { tofu.isPlanSheetPresented = false }
                    .help("Hide this popup; the OpenTofu pane shows the plan, and a notification says when it ends.")
                Button("Cancel") { session.cancel() }
                    .disabled(session.isStopping)
                    .help("Stops tofu plan as Control-C would")
            } else {
                Button("Copy Output") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.plainOutput, forType: .string)
                }
                Button("Edit Options") { session.edit() }
                if session.phase == .ready {
                    Button("Show Plan") {
                        tofu.isPlanSheetPresented = false
                        tofu.showPlanView()
                    }
                    .buttonStyle(PopupButtonStyle(isProminent: true))
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Plan Again") { session.run() }
                }
                Button("Close") { tofu.isPlanSheetPresented = false }
            }
        }
        .buttonStyle(PopupButtonStyle())
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    @ViewBuilder private var status: some View {
        switch session.phase {
        case .running(let since):
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text("\(session.isStopping ? "Stopping" : "Running") tofu plan · "
                         + "\(Int(context.date.timeIntervalSince(since)))s")
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.secondary)
        case .reading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Reading the plan…")
            }
            .foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "xmark.circle.fill")
                .foregroundStyle(Color(nsColor: Ayu.error.color))
                .lineLimit(2)
        case .cancelled:
            Label("Cancelled", systemImage: "stop.circle").foregroundStyle(.secondary)
        case .ready:
            Label(session.statusText, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
        case .configuring:
            EmptyView()
        }
    }
}

/// The output, scrolled to its end as lines arrive.
private struct TofuPlanOutputLines: View {
    let session: TofuPlanSession

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(session.lines) { line in
                        Text(Self.attributed(line))
                            .font(.system(size: 12, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                            .id(line.id)
                    }
                }
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: session.lines.last?.id) { _, last in
                if let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    static func attributed(_ line: TofuPlanSession.Line) -> AttributedString {
        guard !line.runs.isEmpty else { return AttributedString(" ") }
        var text = AttributedString()
        for run in line.runs {
            var part = AttributedString(run.text)
            if let index = run.style.foreground {
                part.foregroundColor = TofuPlanStyle.color(ansi: index)
            } else if line.isError {
                part.foregroundColor = Color(nsColor: Ayu.error.color)
            }
            if run.style.bold { part.inlinePresentationIntent = .stronglyEmphasized }
            if run.style.dim { part.foregroundColor = .secondary }
            if run.style.underline { part.underlineStyle = .single }
            text += part
        }
        return text
    }
}
