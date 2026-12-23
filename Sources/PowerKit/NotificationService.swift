import AgentHookKit
import AppCore
import Foundation
import UserNotifications

/// Delivers auto-stop notifications. Safely no-ops when the process is not a
/// bundled .app (e.g. `swift run` or unit tests), because `UNUserNotificationCenter`
/// requires a valid bundle identifier.
@MainActor
public final class NotificationService: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private var authorizationRequested = false

    private var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    public override init() {
        super.init()
    }

    public func requestAuthorizationIfNeeded() {
        guard isAvailable, !authorizationRequested else { return }
        authorizationRequested = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    public func notify(_ event: AwakeNotification) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        let (title, body) = Self.content(for: event)
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    public static func content(for event: AwakeNotification) -> (title: String, body: String) {
        switch event {
        case .timerExpired:
            return (
                L10n.t("Keep awake ended"),
                L10n.t("The timer finished.")
            )
        case .batteryLow(let percent):
            return (
                L10n.t("Keep awake paused"),
                L10n.format("Battery is at %d%%, below your battery guard.", percent)
            )
        case .agentRetentionLimit(let agent):
            return (
                L10n.t("Keep awake ended"),
                L10n.format(
                    "The %@ session reached the maximum keep-awake limit and was released.",
                    AgentEventRules.displayName(for: agent)
                )
            )
        }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
