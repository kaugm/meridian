import SwiftUI
import MeridianCore

/// The app's scenes: the welcome window, one window per project folder, and
/// the menu bar extra.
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
    @AppStorage(DefaultsKey.showMenuBarExtra) private var showMenuBarExtra = true

    var body: some Scene {
        Window("Welcome to Meridian", id: WindowID.welcome) {
            WelcomeView(model: appDelegate.model)
                .registeringWindowActions(with: appDelegate.model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])

        WindowGroup(for: ProjectRef.self) { $ref in
            ProjectWindow(ref: ref, model: appDelegate.model)
                .registeringWindowActions(with: appDelegate.model)
        }
        .defaultSize(width: 1100, height: 720)
        .handlesExternalEvents(matching: [])
        .commands { AppCommands(model: appDelegate.model) }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarContent(model: appDelegate.model)
        } label: {
            Label("Meridian", systemImage: "globe.americas")
        }
    }
}

/// Identifiers of single-instance scenes.
enum WindowID {
    static let welcome = "welcome"
}

/// UserDefaults keys used by more than one view.
enum DefaultsKey {
    static let showMenuBarExtra = "ShowMenuBarExtra"
}
