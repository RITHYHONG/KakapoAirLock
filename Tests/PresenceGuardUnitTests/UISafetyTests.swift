import Foundation
import Testing
@testable import PresenceGuardCore

@Suite("UI & Notification Safety Tests")
struct UISafetyTests {
    @Test("MenuBarIconRenderer generates non-empty NSImages for all indicator states")
    @MainActor
    func rendersAllMenuBarIndicators() {
        let indicators: [MenuBarIndicator] = [.green, .yellow, .red, .gray]
        for indicator in indicators {
            let image = MenuBarIconRenderer.statusImage(for: indicator)
            #expect(image.size.width > 0)
            #expect(image.size.height > 0)
            #expect(!MenuBarIconRenderer.accessibilityLabel(for: indicator).isEmpty)
        }
    }

    @Test("NotificationManager safely no-ops outside an installed .app bundle")
    func notificationManagerUnbundledSafety() async {
        let manager = NotificationManager(isBundledApp: { false })
        let authorized = await manager.requestAuthorizationIfNeeded()
        #expect(authorized == false)
        await manager.notifyImminentLock(remainingSeconds: 10, soundEnabled: true)
        await manager.notifyError(.cameraUnavailable, soundEnabled: false)
        await manager.notifyCameraRecovered(soundEnabled: false)
        await manager.notifyDryRunLockSimulated(soundEnabled: false)
        manager.clearDeliveredImminentWarnings()
    }
}
