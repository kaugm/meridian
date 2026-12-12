import SwiftUI
import MeridianCore

/// The Phase 00 menu items: File › Open Folder…, Open Recent, the welcome
/// window in the Window menu, and the Debug menu with the smoke test.
///
/// Phase 01 replaces this with `MeridianCommands`, where each action is
/// defined once for menus, context menus and buttons.
struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        // Replaces File › New Window: a project window without a folder makes no sense.
        CommandGroup(replacing: .newItem) {
            Button("Open Folder…") { model.showOpenPanel() }
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recents.paths, id: \.self) { path in
                    Button(ProjectRef.abbreviate(path)) { model.open(path: path) }
                }
                Divider()
                Button("Clear Menu") { model.clearRecents() }
                    .disabled(model.recents.paths.isEmpty)
            }
        }

        CommandGroup(before: .windowList) {
            Button("Welcome to Meridian") { model.showWelcome() }
                .keyboardShortcut("1", modifiers: [.command, .shift])
            Divider()
        }

        CommandMenu("Debug") {
            Button("Post Test Notification") {
                Task { await SmokeTest.postNotification() }
            }
            Toggle("Show Menu Bar Extra", isOn: Binding(
                get: { UserDefaults.standard.object(forKey: DefaultsKey.showMenuBarExtra) as? Bool ?? true },
                set: { UserDefaults.standard.set($0, forKey: DefaultsKey.showMenuBarExtra) }
            ))
        }
    }
}
