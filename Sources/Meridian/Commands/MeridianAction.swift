import MeridianCore
import SwiftUI

/// What an action can act on: the app, and the project of the key window
/// (nil when no project window is key).
@MainActor
struct ActionContext {
    let app: AppModel
    let project: ProjectModel?
}

/// One user-facing action, defined once and used by every surface that
/// offers it: the menu bar, context menus, toolbar items and inline buttons
/// (ARCHITECTURE §3, Menus). Because they share the definition, a label or
/// shortcut can't drift between the menu and the button.
///
/// Actions of features that don't exist yet carry the `phase` they arrive in
/// and are always disabled, so the menus already show the app's full shape.
@MainActor
struct MeridianAction: Identifiable {
    let id: String
    /// The label, which may depend on state ("Show/Hide Bottom Panel").
    let title: (ActionContext) -> String
    let systemImage: String?
    let shortcut: KeyboardShortcut?
    /// The phase that implements the action; until then it stays disabled.
    let phase: Int?
    /// Whether the action shows a checkmark in menus (sidebar modes).
    let isChecked: ((ActionContext) -> Bool)?
    let isEnabled: (ActionContext) -> Bool
    let perform: (ActionContext) -> Void

    /// An implemented action.
    init(
        _ id: String,
        title: @escaping (ActionContext) -> String,
        systemImage: String? = nil,
        shortcut: KeyboardShortcut? = nil,
        isChecked: ((ActionContext) -> Bool)? = nil,
        isEnabled: @escaping (ActionContext) -> Bool = { _ in true },
        perform: @escaping (ActionContext) -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.phase = nil
        self.isChecked = isChecked
        self.isEnabled = isEnabled
        self.perform = perform
    }

    /// An implemented action with a fixed title.
    init(
        _ id: String,
        _ title: String,
        systemImage: String? = nil,
        shortcut: KeyboardShortcut? = nil,
        isChecked: ((ActionContext) -> Bool)? = nil,
        isEnabled: @escaping (ActionContext) -> Bool = { _ in true },
        perform: @escaping (ActionContext) -> Void
    ) {
        self.init(id, title: { _ in title }, systemImage: systemImage, shortcut: shortcut,
                  isChecked: isChecked, isEnabled: isEnabled, perform: perform)
    }

    /// A placeholder for an action that arrives in `phase`: shown, with its
    /// shortcut, but disabled.
    init(_ id: String, _ title: String, systemImage: String? = nil, shortcut: KeyboardShortcut? = nil, phase: Int) {
        self.id = id
        self.title = { _ in title }
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.phase = phase
        self.isChecked = nil
        self.isEnabled = { _ in false }
        self.perform = { _ in }
    }

    /// Whether the action can run now; never for a later phase's placeholder.
    func enabled(in context: ActionContext) -> Bool {
        phase == nil && isEnabled(context)
    }

    /// The shortcut as menus print it (⌥⌘C), for tooltips.
    var shortcutDescription: String? {
        guard let shortcut else { return nil }
        var text = ""
        let modifiers = shortcut.modifiers
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch shortcut.key {
        case .return: text += "↩"
        case .escape: text += "⎋"
        case .delete: text += "⌫"
        case .tab: text += "⇥"
        case .space: text += "Space"
        case .upArrow: text += "↑"
        case .downArrow: text += "↓"
        case .leftArrow: text += "←"
        case .rightArrow: text += "→"
        default: text += String(shortcut.key.character).uppercased()
        }
        return text
    }
}

// MARK: - Surfaces

/// An action as a menu item (menu bar or context menu): its title, shortcut
/// and checkmark. In the menu bar the shortcut is live; in a context menu
/// SwiftUI only displays it.
struct ActionMenuItem: View {
    let action: MeridianAction
    let context: ActionContext

    init(_ action: MeridianAction, _ context: ActionContext) {
        self.action = action
        self.context = context
    }

    var body: some View {
        Group {
            if let isChecked = action.isChecked {
                Toggle(action.title(context), isOn: Binding(
                    get: { isChecked(context) },
                    set: { _ in action.perform(context) }
                ))
            } else {
                Button(action.title(context)) { action.perform(context) }
            }
        }
        .keyboardShortcut(action.shortcut)
        .disabled(!action.enabled(in: context))
    }
}

/// An action as a toolbar or inline button: icon and title, with a tooltip
/// naming the shortcut. It does not register the shortcut itself; the menu
/// bar item already does.
struct ActionButton: View {
    let action: MeridianAction
    let context: ActionContext

    init(_ action: MeridianAction, _ context: ActionContext) {
        self.action = action
        self.context = context
    }

    var body: some View {
        let title = action.title(context)
        Button { action.perform(context) } label: {
            if let image = action.systemImage {
                Label(title, systemImage: image)
            } else {
                Text(title)
            }
        }
        .help(action.shortcutDescription.map { "\(title) (\($0))" } ?? title)
        .disabled(!action.enabled(in: context))
    }
}
