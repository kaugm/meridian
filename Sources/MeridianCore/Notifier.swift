import Foundation
import os
import UserNotifications

/// Posts the macOS notifications Meridian sends when a long operation
/// (push, pull, fetch; later tofu plan) finishes while the user is in
/// another app (REQUIREMENTS, Notifications). Features decide *what* to
/// say; this decides whether to say it (the Settings switch, whether
/// Meridian is in front) and asks for permission the first time.
///
/// It takes whether the app is active as an argument rather than reading
/// `NSApp`, so it stays free of AppKit.
@MainActor
public enum Notifier {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "notifications")
    private static var requestedAuthorization = false

    /// Whether a notification should go out: only with the setting on and
    /// Meridian in the background, since the user is already looking at
    /// the result otherwise.
    public static func shouldPost(enabled: Bool, appIsActive: Bool) -> Bool {
        enabled && !appIsActive
    }

    /// `UNUserNotificationCenter` needs a bundled app; `swift run` and the
    /// test runner have none, and asking there crashes.
    public static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    /// Posts `title` and `body` now if `shouldPost` allows it. Failures
    /// (permission denied) are logged, never shown: the notification is a
    /// courtesy, and the result is in the window either way.
    public static func post(title: String, body: String, enabled: Bool, appIsActive: Bool) {
        guard shouldPost(enabled: enabled, appIsActive: appIsActive), isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        let askFirst = !requestedAuthorization
        requestedAuthorization = true
        Task {
            let center = UNUserNotificationCenter.current()
            do {
                if askFirst { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
                try await center.add(request)
            } catch {
                log.error("notification not posted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
