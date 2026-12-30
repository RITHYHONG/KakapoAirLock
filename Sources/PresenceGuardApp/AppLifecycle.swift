import AppKit
import Foundation
import PresenceGuardCore

/// Owns the production object graph and connects macOS lifecycle/session notifications to `PresenceCoordinator`.
@MainActor
public final class AppLifecycle {
    public let settingsStore: SettingsStore
    public let activityStore: ActivityStore
    public let permissionManager: CameraPermissionManager
    public let loginItemManager: LoginItemManager
    public let sessionStateMonitor: SessionStateMonitor
    public let screenLockManager: ScreenLockManager
    public let notificationManager: NotificationManager
    public let coordinator: PresenceCoordinator

    private var didStart = false

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        activityStore: ActivityStore = ActivityStore(persistenceURL: ActivityStore.defaultPersistenceURL())
    ) {
        self.settingsStore = settingsStore
        self.activityStore = activityStore
        self.permissionManager = CameraPermissionManager()
        self.loginItemManager = LoginItemManager()
        self.sessionStateMonitor = SessionStateMonitor()
        self.notificationManager = NotificationManager()
        self.screenLockManager = ScreenLockManager(sessionLockQuery: sessionStateMonitor)

        let cameraManager = CameraManager(permissionManager: permissionManager)
        let visionProcessor = VisionProcessor()
        let faceDetectionService = FaceDetectionService(
            processor: visionProcessor,
            detectionInterval: settingsStore.configuration.detectionIntervalSeconds,
            policy: DetectionPolicy(configuration: settingsStore.configuration)
        )
        let presenceMonitor = PresenceMonitor(
            cameraManager: cameraManager,
            faceDetectionService: faceDetectionService,
            activityMonitor: ActivityMonitor()
        )

        self.coordinator = PresenceCoordinator(
            settingsStore: settingsStore,
            activityStore: activityStore,
            monitor: presenceMonitor,
            timer: AbsenceTimer(),
            clock: SystemClock(),
            screenLockController: screenLockManager,
            notificationDispatcher: notificationManager,
            sessionLockQuery: sessionStateMonitor
        )
    }

    public func applicationDidFinishLaunching() {
        guard !didStart else { return }
        didStart = true

        activityStore.record(
            category: .lifecycle,
            message: "PresenceGuard launched (v\(AppVersionInfo.shortVersion))"
        )

        sessionStateMonitor.setEventHandler { [weak self] event in
            Task { @MainActor [weak self] in
                self?.coordinator.handleSessionLifecycleEvent(event)
            }
        }
        sessionStateMonitor.start()

        if settingsStore.configuration.showDesktopNotifications {
            let notifier = notificationManager
            Task {
                _ = await notifier.requestAuthorizationIfNeeded()
            }
        }

        coordinator.startIfConfiguredOnLaunch()
    }

    public func applicationWillTerminate() {
        sessionStateMonitor.stop()
        coordinator.shutdown()
        activityStore.record(category: .lifecycle, message: "PresenceGuard terminating cleanly")
    }
}
