import AppKit
import MeridianCore
import UserNotifications

/// Receives the AppKit events SwiftUI has no scene API for: `meridian://`
/// URLs from `mrd`, folders dropped on the Dock icon, `--project` launch
/// arguments and Dock-icon clicks with no window open. Each becomes a call on
/// the shared `AppModel`. A launch with nothing to open reopens the most
/// recent folder.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// The app-wide model; scenes reach it through the delegate adaptor.
    let model = AppModel()

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchTiming.mark("did finish launching")
        UNUserNotificationCenter.current().delegate = self
        ContextMenus.install()
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: FileTreeBenchmark.argument), arguments.indices.contains(index + 1) {
            FileTreeBenchmark.run(output: URL(fileURLWithPath: arguments[index + 1]), app: model)
        } else if let index = arguments.firstIndex(of: EditorBenchmark.argument), arguments.indices.contains(index + 1) {
            EditorBenchmark.run(output: URL(fileURLWithPath: arguments[index + 1]), app: model)
        } else if let index = arguments.firstIndex(of: TerminalBenchmark.argument), arguments.indices.contains(index + 1) {
            TerminalBenchmark.run(output: URL(fileURLWithPath: arguments[index + 1]), app: model)
        } else if let index = arguments.firstIndex(of: BudgetBenchmark.argument), arguments.indices.contains(index + 1) {
            BudgetBenchmark.run(output: URL(fileURLWithPath: arguments[index + 1]), app: model)
        } else if let request = LaunchRequest(arguments: arguments) {
            model.open(request)
        } else {
            model.openMostRecentAtLaunch()
        }
    }

    /// Asks about unsaved changes before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.reviewChangesBeforeQuit()
    }

    /// Saves each open project's layout and choices before quitting; window
    /// views don't get `onDisappear` when the app terminates.
    func applicationWillTerminate(_ notification: Notification) {
        model.saveAllProjects()
    }

    /// Keeps the app running with no windows, like a document app: the Dock
    /// icon, `mrd` and the main menu can all bring a window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A Dock-icon click with no visible window reopens the most recent
    /// folder (or shows the welcome window when there is none). Returning
    /// false then keeps SwiftUI from also opening its first scene, the
    /// welcome window, on top.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        model.openMostRecent()
        return false
    }

    // MARK: Opening

    /// `mrd` URLs and file URLs (Dock drop, Finder "Open With") both land here.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let request = LaunchRequest(url: url) { model.open(request) }
        }
    }

    // MARK: Notifications

    /// Shows banners even while Meridian is frontmost. Later phases only post
    /// when the window is in the background, but the smoke test needs to see
    /// the banner immediately.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
