import SwiftUI
import MeridianCore

/// The app's scenes: the welcome window, one window per project folder, the
/// Settings window, the exec check window and the menu bar extra.
///
/// The welcome window is the first scene and always presented at launch, so
/// there is a SwiftUI view to lend `AppModel` its `openWindow` action before
/// any `mrd` request or Dock drop is handled. Project windows dismiss it as
/// they appear.
///
/// `mrd` URLs and Dock drops are handled by `AppDelegate`, so every scene
/// declares `handlesExternalEvents(matching: [])`; otherwise SwiftUI also
/// opens a window of its own (the welcome window) for each incoming URL.
@main
struct MeridianApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private var model: AppModel { appDelegate.model }

    var body: some Scene {
        Window("Welcome to Meridian", id: WindowID.welcome) {
            WelcomeView(model: model)
                .registeringWindowActions(with: model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        // Window › Welcome to Meridian (with its shortcut) comes from MeridianCommands.
        .commandsRemoved()

        WindowGroup(for: ProjectRef.self) { $ref in
            ProjectWindow(ref: ref, app: model)
                .registeringWindowActions(with: model)
        }
        .defaultSize(width: 1100, height: 720)
        .handlesExternalEvents(matching: [])
        .commands { MeridianMenus(app: model) }

        Window("Exec Check", id: WindowID.execCheck) {
            ExecCheckView(model: model)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        // Opened from Debug › Run git --version, not the Window menu.
        .commandsRemoved()

        Settings {
            SettingsView(app: model)
        }
        .handlesExternalEvents(matching: [])

        MenuBarExtra(isInserted: Binding(
            get: { model.settings.showMenuBarExtra },
            set: { model.settings.showMenuBarExtra = $0 }
        )) {
            MenuBarContent(model: model)
        } label: {
            Label("Meridian", systemImage: "globe.americas")
        }
    }
}

/// Identifiers of single-instance scenes.
enum WindowID {
    static let welcome = "welcome"
    static let execCheck = "exec-check"
}
