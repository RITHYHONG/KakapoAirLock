import Foundation
import os
import Testing
@testable import PresenceGuardCore

private final class MockCameraManager: CameraManaging, @unchecked Sendable {
    private struct State {
        var sessionState: CameraSessionState = .stopped
        var startCount = 0
        var stopCount = 0
        var devices: [CameraDeviceInfo] = [
            CameraDeviceInfo(id: "mock-builtin", name: "Mock Built-In Camera", isBuiltIn: true)
        ]
        var eventHandler: (@Sendable (CameraEvent) -> Void)?
        var startError: PresenceError?
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    var startCount: Int { lock.withLock { $0.startCount } }
    var stopCount: Int { lock.withLock { $0.stopCount } }
    var currentState: CameraSessionState { lock.withLock { $0.sessionState } }

    func setStartError(_ error: PresenceError?) {
        lock.withLock { $0.startError = error }
    }

    func availableCameras() -> [CameraDeviceInfo] {
        lock.withLock { $0.devices }
    }

    func setFrameConsumer(_ consumer: (any CameraFrameConsumer)?) {}

    func setEventHandler(_ handler: (@Sendable (CameraEvent) -> Void)?) {
        lock.withLock { $0.eventHandler = handler }
    }

    func start(preferredCameraID: String?) async throws {
        let (err, device, handler) = lock.withLock { state -> (PresenceError?, CameraDeviceInfo, (@Sendable (CameraEvent) -> Void)?) in
            state.startCount += 1
            if let err = state.startError {
                state.sessionState = .failed(err)
                return (err, state.devices[0], state.eventHandler)
            }
            state.sessionState = .running(state.devices[0])
            return (nil, state.devices[0], state.eventHandler)
        }
        if let err {
            handler?(.stateChanged(.failed(err)))
            throw err
        }
        handler?(.stateChanged(.running(device)))
    }

    func stop() async {
        let handler = lock.withLock { state -> (@Sendable (CameraEvent) -> Void)? in
            state.stopCount += 1
            state.sessionState = .stopped
            return state.eventHandler
        }
        handler?(.stateChanged(.stopped))
    }
}

private final class MockScreenLockController: ScreenLockControlling, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (count: 0, result: Result<Void, PresenceError>.success(())))

    var triggerCount: Int { lock.withLock { $0.count } }

    func setResult(_ result: Result<Void, PresenceError>) {
        lock.withLock { $0.result = result }
    }

    func lockScreen(method: ScreenLockMethod) async -> Result<Void, PresenceError> {
        lock.withLock { state in
            state.count += 1
            return state.result
        }
    }
}

private final class MockActivityMonitor: ActivityMonitoring, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<TimeInterval?>(initialState: 120.0)

    func setIdleSeconds(_ seconds: TimeInterval?) {
        lock.withLock { $0 = seconds }
    }

    func secondsSinceLastUserInput() -> TimeInterval? {
        lock.withLock { $0 }
    }
}

private final class MockNotificationDispatcher: UserNotificationDispatching, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (imminent: 0, errors: 0, recovered: 0, dryRun: 0))

    var dryRunCount: Int { lock.withLock { $0.dryRun } }

    func notifyImminentLock(remainingSeconds: TimeInterval, soundEnabled: Bool) async {
        lock.withLock { $0.imminent += 1 }
    }

    func notifyError(_ error: PresenceError, soundEnabled: Bool) async {
        lock.withLock { $0.errors += 1 }
    }

    func notifyCameraRecovered(soundEnabled: Bool) async {
        lock.withLock { $0.recovered += 1 }
    }

    func notifyDryRunLockSimulated(soundEnabled: Bool) async {
        lock.withLock { $0.dryRun += 1 }
    }
}

private final class MutableClock: ClockProtocol, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (date: Date(timeIntervalSince1970: 1_760_000_000), mono: 100.0))

    var now: Date { lock.withLock { $0.date } }
    var monotonicSeconds: TimeInterval { lock.withLock { $0.mono } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { state in
            state.date = state.date.addingTimeInterval(seconds)
            state.mono += seconds
        }
    }
}

@Suite("PresenceCoordinator & ActivityMonitor Tests")
struct PresenceCoordinatorTests {
    @Test("Coordinator starts, pauses, resumes, and triggers screen lock cleanly with injected dependencies")
    @MainActor
    func coordinatorEndToEndFlow() async {
        let suite = "com.presenceguard.coord.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsStore(userDefaults: defaults)
        settings.configuration.absenceTimeout = .thirtySeconds
        settings.configuration.absenceDebounceSeconds = 2.0
        settings.configuration.supplementaryActivityMode = .disabled

        let activityStore = ActivityStore(maxEntries: 50)
        let mockCamera = MockCameraManager()
        let mockActivity = MockActivityMonitor()
        let mockLock = MockScreenLockController()
        let clock = MutableClock()

        let monitor = PresenceMonitor(
            cameraManager: mockCamera,
            faceDetectionService: FaceDetectionService(),
            activityMonitor: mockActivity
        )

        let coordinator = PresenceCoordinator(
            settingsStore: settings,
            activityStore: activityStore,
            monitor: monitor,
            timer: AbsenceTimer(),
            clock: clock,
            screenLockController: mockLock
        )

        coordinator.startMonitoring()
        #expect(coordinator.state == .initializing)
        #expect(coordinator.menuBarIndicator == .gray)

        // Face detected -> Present (Green)
        coordinator.send(.detectionReceived(DetectionResult(monotonicTimestamp: clock.monotonicSeconds, faceDetected: true), hidIdleSeconds: 10))
        #expect(coordinator.state == .present)
        #expect(coordinator.menuBarIndicator == .green)

        // Face absent across debounce -> Possibly Away (Yellow)
        coordinator.send(.detectionReceived(DetectionResult(monotonicTimestamp: clock.monotonicSeconds, faceDetected: false), hidIdleSeconds: 10))
        clock.advance(by: 2.5)
        coordinator.send(.detectionReceived(DetectionResult(monotonicTimestamp: clock.monotonicSeconds, faceDetected: false), hidIdleSeconds: 12.5))
        #expect(coordinator.state == .possiblyAway(elapsed: 0, remaining: 30))
        #expect(coordinator.menuBarIndicator == .yellow)

        // Advance to imminent threshold -> Red
        clock.advance(by: 24)
        coordinator.send(.countdownTick(hidIdleSeconds: 36))
        #expect(coordinator.menuBarIndicator == .red)

        // Advance past expiration -> Locking -> Locked (triggerCount == 1)
        clock.advance(by: 8)
        coordinator.send(.countdownTick(hidIdleSeconds: 44))
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(mockLock.triggerCount == 1)
        #expect(coordinator.state == .locked)
        #expect(coordinator.menuBarIndicator == .gray)

        coordinator.shutdown()
    }

    @Test("IOKit ActivityMonitor returns non-negative finite idle seconds on macOS")
    func ioKitActivityMonitorProbe() {
        let monitor = ActivityMonitor()
        if let idle = monitor.secondsSinceLastUserInput() {
            #expect(idle >= 0)
            #expect(idle.isFinite)
        }
    }

    @Test("Dry-Run mode is session-only, suppresses real lock on countdown expiry, and updates telemetry")
    @MainActor
    func dryRunModeSuppressesRealLockAndRecordsTelemetry() async {
        let suite = "com.presenceguard.dryrun.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SettingsStore(userDefaults: defaults)
        settings.configuration.absenceTimeout = .thirtySeconds
        settings.configuration.absenceDebounceSeconds = 2.0
        settings.configuration.supplementaryActivityMode = .disabled
        settings.configuration.showDesktopNotifications = true

        let activityStore = ActivityStore(maxEntries: 50)
        let mockCamera = MockCameraManager()
        let mockActivity = MockActivityMonitor()
        let mockLock = MockScreenLockController()
        let mockNotifier = MockNotificationDispatcher()
        let clock = MutableClock()

        let monitor = PresenceMonitor(
            cameraManager: mockCamera,
            faceDetectionService: FaceDetectionService(),
            activityMonitor: mockActivity
        )

        let coordinator = PresenceCoordinator(
            settingsStore: settings,
            activityStore: activityStore,
            monitor: monitor,
            timer: AbsenceTimer(),
            clock: clock,
            screenLockController: mockLock,
            notificationDispatcher: mockNotifier
        )

        // Session-only safety default: must start disabled even on fresh instance.
        #expect(coordinator.isDryRunLockEnabled == false)
        coordinator.isDryRunLockEnabled = true

        coordinator.startMonitoring()
        let presentDetection = DetectionResult(
            monotonicTimestamp: clock.monotonicSeconds,
            faceDetected: true,
            faceCount: 1,
            maxConfidence: 0.92,
            ambientLuminance: 0.65
        )
        coordinator.send(.detectionReceived(presentDetection, hidIdleSeconds: 4.5))
        #expect(coordinator.lastDetectionResult == presentDetection)
        #expect(coordinator.lastHIDIdleSeconds == 4.5)
        #expect(coordinator.sampleLiveHIDIdleSeconds() == 120.0)

        // Trigger absence debounce + countdown expiry
        coordinator.send(.detectionReceived(DetectionResult(monotonicTimestamp: clock.monotonicSeconds, faceDetected: false), hidIdleSeconds: 10))
        clock.advance(by: 2.5)
        coordinator.send(.detectionReceived(DetectionResult(monotonicTimestamp: clock.monotonicSeconds, faceDetected: false), hidIdleSeconds: 12.5))
        clock.advance(by: 32)
        coordinator.send(.countdownTick(hidIdleSeconds: 44.5))

        try? await Task.sleep(nanoseconds: 50_000_000)

        #expect(mockLock.triggerCount == 0)
        #expect(coordinator.dryRunLockCount == 1)
        #expect(coordinator.lastDryRunLockAt != nil)
        #expect(mockNotifier.dryRunCount == 1)
        #expect(coordinator.state == .paused(until: nil))

        // Fresh coordinator sharing the same UserDefaults must NEVER persist Dry-Run enabled
        let restartedCoordinator = PresenceCoordinator(
            settingsStore: SettingsStore(userDefaults: defaults),
            activityStore: ActivityStore(maxEntries: 50),
            monitor: monitor,
            timer: AbsenceTimer(),
            clock: clock,
            screenLockController: mockLock
        )
        #expect(restartedCoordinator.isDryRunLockEnabled == false)

        coordinator.shutdown()
        restartedCoordinator.shutdown()
    }

    @Test("Manual screen lock test respects Dry-Run mode and executes real lock only when disabled")
    @MainActor
    func manualScreenLockTestRespectsDryRun() async {
        let suite = "com.presenceguard.manuallock.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let mockLock = MockScreenLockController()
        let mockNotifier = MockNotificationDispatcher()
        let coordinator = PresenceCoordinator(
            settingsStore: SettingsStore(userDefaults: defaults),
            activityStore: ActivityStore(maxEntries: 20),
            monitor: PresenceMonitor(
                cameraManager: MockCameraManager(),
                faceDetectionService: FaceDetectionService(),
                activityMonitor: MockActivityMonitor()
            ),
            timer: AbsenceTimer(),
            clock: MutableClock(),
            screenLockController: mockLock,
            notificationDispatcher: mockNotifier
        )

        coordinator.isDryRunLockEnabled = true
        let dryResult = await coordinator.triggerManualScreenLockTest()
        if case .failure = dryResult { Issue.record("Expected Dry-Run manual test to succeed") }
        #expect(mockLock.triggerCount == 0)
        #expect(coordinator.dryRunLockCount == 1)

        coordinator.isDryRunLockEnabled = false
        let realResult = await coordinator.triggerManualScreenLockTest()
        if case .failure = realResult { Issue.record("Expected live manual lock test to succeed") }
        #expect(mockLock.triggerCount == 1)

        coordinator.shutdown()
    }

    @Test("ProcessMetricsSampler reports positive finite physical memory footprint")
    func processMetricsSamplerReturnsPositiveMB() {
        let mb = ProcessMetricsSampler.currentPhysicalFootprintMB()
        #expect(mb > 0)
        #expect(mb.isFinite)
    }
}
