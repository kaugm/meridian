import AppKit
import SwiftUI
import UserNotifications
import MeridianCore
import os

/// Phase 00 smoke test: confirms an ad-hoc-signed, unsandboxed bundle can post
/// `UserNotifications` and show a `MenuBarExtra` (ADR 0001) before later
/// phases rely on both for plan/push completion and SSO expiry.
enum SmokeTest {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "smoke-test")

    /// Asks for permission if needed, posts a test notification, and reports
    /// the outcome in an alert so it can be recorded.
    @MainActor
    static func postNotification() async {
        let center = UNUserNotificationCenter.current()
        let outcome: String
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            let settings = await center.notificationSettings()
            if granted {
                let content = UNMutableNotificationContent()
                content.title = "Meridian"
                content.body = "Notifications work in this build."
                content.sound = .default
                try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
                outcome = "Posted. Authorization: \(describe(settings.authorizationStatus)), alert style: \(describe(settings.alertStyle))."
            } else {
                outcome = "Permission denied (\(describe(settings.authorizationStatus))). Enable Meridian in System Settings › Notifications."
            }
        } catch {
            outcome = "Failed: \(error.localizedDescription)"
        }
        log.notice("notification smoke test: \(outcome, privacy: .public)")

        let alert = NSAlert()
        alert.messageText = "Notification smoke test"
        alert.informativeText = outcome
        alert.runModal()
    }

    private static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "not determined"
        case .denied: "denied"
        case .authorized: "authorized"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown"
        }
    }

    private static func describe(_ style: UNAlertStyle) -> String {
        switch style {
        case .none: "none"
        case .banner: "banner"
        case .alert: "alert"
        @unknown default: "unknown"
        }
    }
}

/// The menu bar extra's menu. In Phase 00 it proves the extra works; Phase 09
/// turns it into the AWS profile and SSO-expiry menu.
struct MenuBarContent: View {
    let model: AppModel

    var body: some View {
        Text("Meridian \(MeridianVersion.string)")
        Divider()
        Button("Open Folder…") { model.showOpenPanel() }
        Button("Post Test Notification") {
            Task { await SmokeTest.postNotification() }
        }
        Divider()
        Button("Quit Meridian") { NSApp.terminate(nil) }
    }
}
