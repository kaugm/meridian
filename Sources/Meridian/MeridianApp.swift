import SwiftUI
import MeridianCore

/// The app's scenes: the welcome window, one window per project folder, the
/// Settings window and the exec check window. There is no menu bar extra:
/// everything lives in the project windows and the main menu.
///
/// The welcome window is the first scene and presented at a plain launch, so
/// there is a SwiftUI view to lend `AppModel` its `openWindow` action. Project
/// windows dismiss it as they appear.
///
/// `mrd` URLs and Dock drops are handled by `AppDelegate`, so every scene
/// declares `handlesExternalEvents(matching: [])`; otherwise SwiftUI also
/// opens a window of its own (the welcome window) for each incoming URL. The
/// catch: launched by such a URL, SwiftUI presents no window at all, so the
/// menu bar (`MeridianMenus`) lends `openWindow` as well.
@main
struct MeridianApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    private var model: AppModel { appDelegate.model }

    /// Turns off AppKit's AutoFill heuristics before any window exists.
    /// AppKit re-runs them about once a second while a text input view has
    /// focus (the terminal's caret blinks), which kept an idle window with
    /// a terminal tab from ever sleeping (Phase 13). Meridian has no forms
    /// to fill, and already drops AutoFill from its context menus. A
    /// registered default, so `defaults write` can still override it.
    init() {
        LaunchTiming.mark("app init")
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicControllerEnabled": false])
    }

    var body: some Scene {
        Window("Welcome to Meridian", id: WindowID.welcome) {
            WelcomeView(model: model)
                .registeringWindowActions(with: model)
                .tint(PaneStyle.accent)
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
        // The window draws its own title bar: the editor's tabs (ADR 0007).
        .windowStyle(.hiddenTitleBar)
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
                .tint(PaneStyle.accent)
        }
        .handlesExternalEvents(matching: [])
    }
}

/// Identifiers of single-instance scenes.
enum WindowID {
    static let welcome = "welcome"
    static let execCheck = "exec-check"
}
