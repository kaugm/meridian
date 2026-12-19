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

/// The Plan popup (Phase 11, ADR 0029): the plan's options. It is a
/// `StatusMenuPopup` above the status bar at the side pane's edge, like
/// the status bar's popups, not a sheet. Plan closes it and streams tofu's
/// output into the editor area (`TofuPlanArea`, ADR 0046).
@MainActor
enum TofuPlanPopup {
    static let id = "tofu-plan"
    static let size = NSSize(width: 760, height: 540)

    /// Opens or closes the popup to match `TofuStore.isPlanPopupPresented`.
    static func update(shown: Bool, project: ProjectModel) {
        guard shown else {
            StatusMenuPopup.dismiss(id: id)
            return
        }
        guard let window = project.window else {
            project.tofu.isPlanPopupPresented = false
            return
        }
        let tofu = project.tofu
        StatusMenuPopup.present(id: id, in: window, size: size,
                                onClose: { tofu.isPlanPopupPresented = false }) {
            TofuPlanPopupContent(tofu: tofu)
        }
    }
}

/// The popup's content: the plan being configured, which a new Plan…
/// replaces while the popup is open.
private struct TofuPlanPopupContent: View {
    let tofu: TofuStore

    var body: some View {
        if let draft = tofu.planDraft {
            TofuPlanOptionsForm(session: draft, tofu: tofu)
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
                Button("Cancel") { tofu.isPlanPopupPresented = false }
                    .buttonStyle(PopupButtonStyle())
                Button(session.destroy ? "Plan Destroy" : "Plan") { tofu.runPlanDraft() }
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
private struct TofuPlanHeader: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ModeGlyph.tofu.icon(size: 12).foregroundStyle(.secondary)
            Text(title).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
    }
}
