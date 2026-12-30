import Foundation
import UserNotifications

/// Native macOS desktop notification dispatcher backed by `UNUserNotificationCenter`.
/// Safely no-ops when executed outside a `.app` bundle (e.g., `swift test` or raw CLI runs).
public final class NotificationManager: UserNotificationDispatching, Sendable {
    private let isBundledApp: @Sendable () -> Bool

    public init(
        isBundledApp: @escaping @Sendable () -> Bool = {
            Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        }
    ) {
        self.isBundledApp = isBundledApp
    }

    public func requestAuthorizationIfNeeded() async -> Bool {
        guard isBundledApp() else { return false }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied, .ephemeral:
            return false
        @unknown default:
            return false
        }
    }

    public func notifyImminentLock(remainingSeconds: TimeInterval, soundEnabled: Bool) async {
        let secs = max(1, Int(ceil(remainingSeconds)))
        await postNotification(
            identifier: "com.presenceguard.imminent-lock",
            title: "Locking Mac in \(secs)s",
            body: "No person detected. Return to your desk to cancel automatic screen lock.",
            soundEnabled: soundEnabled
        )
    }

    public func notifyError(_ error: PresenceError, soundEnabled: Bool) async {
        await postNotification(
            identifier: "com.presenceguard.error.\(error.shortTitle)",
            title: "PresenceGuard: \(error.shortTitle)",
            body: "\(error.localizedDescription) Automatic locking is paused safely.",
            soundEnabled: soundEnabled
        )
    }

    public func notifyCameraRecovered(soundEnabled: Bool) async {
        await postNotification(
            identifier: "com.presenceguard.camera-recovered",
            title: "PresenceGuard Resumed",
            body: "Camera became available again and local presence monitoring has resumed.",
            soundEnabled: soundEnabled
        )
    }

    public func notifyDryRunLockSimulated(soundEnabled: Bool) async {
        await postNotification(
            identifier: "com.presenceguard.dry-run-lock",
            title: "PresenceGuard (Dry-Run): Lock Simulated",
            body: "Absence countdown completed. Real screen lock was suppressed because Dry-Run Mode is active.",
            soundEnabled: soundEnabled
        )
    }

    public func clearDeliveredImminentWarnings() {
        guard isBundledApp() else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: ["com.presenceguard.imminent-lock"]
        )
    }

    private func postNotification(
        identifier: String,
        title: String,
        body: String,
        soundEnabled: Bool
    ) async {
        guard isBundledApp() else { return }
        let granted = await requestAuthorizationIfNeeded()
        guard granted else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if soundEnabled {
            content.sound = .default
        }

        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
}
