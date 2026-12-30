import Foundation
import Observation

/// Lightweight protocol boundary for screen locking (implemented concretely in M5).
public protocol ScreenLockControlling: Sendable {
    func lockScreen(method: ScreenLockMethod) async -> Result<Void, PresenceError>
}

/// Lightweight protocol boundary for user notifications (implemented concretely in M6).
public protocol UserNotificationDispatching: Sendable {
    func notifyImminentLock(remainingSeconds: TimeInterval, soundEnabled: Bool) async
    func notifyError(_ error: PresenceError, soundEnabled: Bool) async
    func notifyCameraRecovered(soundEnabled: Bool) async
    func notifyDryRunLockSimulated(soundEnabled: Bool) async
}

/// Lightweight protocol boundary for session lock status queries (implemented concretely in M5).
public protocol SessionLockQuerying: Sendable {
    var isScreenCurrentlyLocked: Bool { get }
}

/// No-op defaults used before M5/M6 or in isolated unit tests.
public struct NoOpScreenLockController: ScreenLockControlling {
    public init() {}
    public func lockScreen(method: ScreenLockMethod) async -> Result<Void, PresenceError> {
        .success(())
    }
}

public struct NoOpNotificationDispatcher: UserNotificationDispatching {
    public init() {}
    public func notifyImminentLock(remainingSeconds: TimeInterval, soundEnabled: Bool) async {}
    public func notifyError(_ error: PresenceError, soundEnabled: Bool) async {}
    public func notifyCameraRecovered(soundEnabled: Bool) async {}
    public func notifyDryRunLockSimulated(soundEnabled: Bool) async {}
}

public struct DefaultSessionLockQuery: SessionLockQuerying {
    public init() {}
    public var isScreenCurrentlyLocked: Bool { false }
}

/// Main-actor application coordinator owning the presence state machine and executing its side effects.
@MainActor
@Observable
public final class PresenceCoordinator {
    public private(set) var state: PresenceState
    public private(set) var availableCameras: [CameraDeviceInfo] = []
    public private(set) var cameraState: CameraSessionState = .stopped
    public private(set) var lastDetectionMetrics: DetectionMetrics = DetectionMetrics()
    public private(set) var lastDetectionResult: DetectionResult?
    public private(set) var lastHIDIdleSeconds: TimeInterval?
    public private(set) var isLowLightDetected: Bool = false
    public private(set) var isActivityOverrideActive: Bool = false
    public private(set) var isActivityOverrideExhausted: Bool = false
    public private(set) var isHIDFallbackActive: Bool = false

    /// Session-only Dry-Run toggle (never persisted across app restarts for safety).
    public var isDryRunLockEnabled: Bool = false {
        didSet {
            guard oldValue != isDryRunLockEnabled else { return }
            activityStore.record(
                category: .settings,
                message: isDryRunLockEnabled
                    ? "Dry-Run Lock Mode enabled (session only; real screen lock suppressed)"
                    : "Dry-Run Lock Mode disabled (real screen lock active)",
                timestamp: clock.now
            )
        }
    }
    public private(set) var dryRunLockCount: Int = 0
    public private(set) var lastDryRunLockAt: Date?

    public let settingsStore: SettingsStore
    public let activityStore: ActivityStore

    private var stateMachine: PresenceStateMachine
    private let monitor: PresenceMonitor
    private let timer: AbsenceTimer
    private let clock: any ClockProtocol
    private var screenLockController: any ScreenLockControlling
    private var notificationDispatcher: any UserNotificationDispatching
    private var sessionLockQuery: any SessionLockQuerying
    private var cameraTask: Task<Void, Never>?
    private var lockTask: Task<Void, Never>?
    private var activeConfiguredCameraID: String?

    public init(
        settingsStore: SettingsStore,
        activityStore: ActivityStore,
        monitor: PresenceMonitor = PresenceMonitor(),
        timer: AbsenceTimer = AbsenceTimer(),
        clock: any ClockProtocol = SystemClock(),
        screenLockController: any ScreenLockControlling = NoOpScreenLockController(),
        notificationDispatcher: any UserNotificationDispatching = NoOpNotificationDispatcher(),
        sessionLockQuery: any SessionLockQuerying = DefaultSessionLockQuery()
    ) {
        self.settingsStore = settingsStore
        self.activityStore = activityStore
        self.monitor = monitor
        self.timer = timer
        self.clock = clock
        self.screenLockController = screenLockController
        self.notificationDispatcher = notificationDispatcher
        self.sessionLockQuery = sessionLockQuery

        let initialState: PresenceState = sessionLockQuery.isScreenCurrentlyLocked ? .locked : .paused(until: nil)
        self.stateMachine = PresenceStateMachine(
            configuration: settingsStore.configuration,
            initialState: initialState
        )
        self.state = initialState
        self.activeConfiguredCameraID = settingsStore.configuration.selectedCameraID
        self.availableCameras = monitor.availableCameras()

        wireMonitorCallbacks()
    }

    public func attachSystemServices(
        screenLockController: any ScreenLockControlling,
        notificationDispatcher: any UserNotificationDispatching,
        sessionLockQuery: any SessionLockQuerying
    ) {
        self.screenLockController = screenLockController
        self.notificationDispatcher = notificationDispatcher
        self.sessionLockQuery = sessionLockQuery
    }

    public var menuBarIndicator: MenuBarIndicator {
        state.menuBarIndicator(imminentThreshold: settingsStore.configuration.imminentLockThresholdSeconds)
    }

    public func startIfConfiguredOnLaunch() {
        refreshCameras()
        if sessionLockQuery.isScreenCurrentlyLocked {
            send(.sessionLocked)
            return
        }
        if settingsStore.configuration.startMonitoringAutomatically && settingsStore.configuration.isMonitoringEnabled {
            startMonitoring()
        }
    }

    public func startMonitoring() {
        settingsStore.configuration.isMonitoringEnabled = true
        send(.configurationUpdated(settingsStore.configuration))
        send(.startMonitoring)
    }

    public func stopMonitoring() {
        settingsStore.configuration.isMonitoringEnabled = false
        send(.configurationUpdated(settingsStore.configuration))
        send(.stopMonitoring)
    }

    public func pause(forMinutes minutes: Int) {
        let resumeDate = clock.now.addingTimeInterval(TimeInterval(minutes * 60))
        send(.pause(until: resumeDate))
    }

    public func resumeMonitoring() {
        settingsStore.configuration.isMonitoringEnabled = true
        send(.configurationUpdated(settingsStore.configuration))
        send(.resume)
    }

    public func applyConfigurationChanges() {
        let config = settingsStore.configuration
        let cameraSelectionChanged = (config.selectedCameraID != activeConfiguredCameraID)
        activeConfiguredCameraID = config.selectedCameraID
        monitor.updateDetectionConfiguration(config)
        send(.configurationUpdated(config))
        // Only restart capture hardware if the user switched camera devices while monitoring.
        if cameraSelectionChanged && state.isCameraRequired {
            restartCamera()
        }
    }

    public func refreshCameras() {
        availableCameras = monitor.availableCameras()
    }

    /// On-demand read of system HID idle time for the Live Diagnostics panel.
    public func sampleLiveHIDIdleSeconds() -> TimeInterval? {
        let idle = monitor.currentHIDIdleSeconds()
        lastHIDIdleSeconds = idle
        return idle
    }

    /// Explicit manual lock verification action triggered from Settings → Diagnostics after user confirmation.
    public func triggerManualScreenLockTest() async -> Result<Void, PresenceError> {
        let config = settingsStore.configuration
        if isDryRunLockEnabled {
            dryRunLockCount += 1
            lastDryRunLockAt = clock.now
            activityStore.record(
                category: .screenLock,
                message: "Dry-Run manual lock test simulated (real lock suppressed)",
                timestamp: clock.now
            )
            if config.showDesktopNotifications {
                await notificationDispatcher.notifyDryRunLockSimulated(soundEnabled: config.enableSoundNotifications)
            }
            return .success(())
        }

        activityStore.record(
            category: .screenLock,
            message: "Manual screen lock test triggered by user (\(config.screenLockMethod.displayName))",
            timestamp: clock.now
        )
        let result = await screenLockController.lockScreen(method: config.screenLockMethod)
        if case .failure(let error) = result {
            activityStore.record(
                category: .screenLock,
                message: "Manual screen lock test failed: \(error.localizedDescription)",
                timestamp: clock.now
            )
        }
        return result
    }

    public func handleSessionLocked() {
        send(.sessionLocked)
    }

    public func handleSessionUnlocked() {
        send(.sessionUnlocked)
    }

    public func handleSystemWillSleep() {
        send(.systemWillSleep)
    }

    public func handleSystemDidWake() {
        let locked = sessionLockQuery.isScreenCurrentlyLocked
        send(.systemDidWake(isScreenLocked: locked))
    }

    public func handleSessionLifecycleEvent(_ event: SessionLifecycleEvent) {
        switch event {
        case .screenLocked:
            send(.sessionLocked)
        case .screenUnlocked:
            send(.sessionUnlocked)
        case .systemWillSleep, .displaysDidSleep, .sessionResignedActive:
            send(.systemWillSleep)
        case .systemDidWake(let isLocked), .displaysDidWake(let isLocked), .sessionBecameActive(let isLocked):
            send(.systemDidWake(isScreenLocked: isLocked))
        case .screenParametersChanged(let displayCount):
            activityStore.record(
                category: .lifecycle,
                message: "Display configuration updated (\(displayCount) active display\(displayCount == 1 ? "" : "s"))",
                timestamp: clock.now
            )
            refreshCameras()
        }
    }

    public func shutdown() {
        timer.cancelAll()
        cameraTask?.cancel()
        lockTask?.cancel()
        let monitorRef = monitor
        Task.detached(priority: .userInitiated) {
            await monitorRef.stop()
        }
    }

    // MARK: - Internal Event Dispatch

    internal func send(_ input: PresenceInput) {
        if case .detectionReceived(let result, let hidIdle) = input {
            lastDetectionResult = result
            lastHIDIdleSeconds = hidIdle
        } else if case .countdownTick(let hidIdle) = input {
            if let hidIdle { lastHIDIdleSeconds = hidIdle }
        }
        let transition = stateMachine.handle(
            input,
            monotonicNow: clock.monotonicSeconds,
            wallNow: clock.now
        )
        syncObservableState()
        execute(transition.effects)
    }

    private func syncObservableState() {
        state = stateMachine.state
        isLowLightDetected = stateMachine.isLowLightDetected
        isActivityOverrideActive = stateMachine.isActivityOverrideActive
        isActivityOverrideExhausted = stateMachine.isActivityOverrideExhausted
        isHIDFallbackActive = stateMachine.isHIDFallbackActive
        lastDetectionMetrics = monitor.detectionMetrics
    }

    private func wireMonitorCallbacks() {
        monitor.configure(
            with: settingsStore.configuration,
            onDetection: { [weak self] result, hidIdle in
                Task { @MainActor [weak self] in
                    self?.send(.detectionReceived(result, hidIdleSeconds: hidIdle))
                }
            },
            onCameraEvent: { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.handleCameraEvent(event)
                }
            }
        )
    }

    private func handleCameraEvent(_ event: CameraEvent) {
        switch event {
        case .stateChanged(let sessionState):
            cameraState = sessionState
        case .devicesChanged(let devices):
            availableCameras = devices
            if case .error(let err) = state, err == .cameraDisconnected || err == .cameraUnavailable {
                let preferred = settingsStore.configuration.selectedCameraID
                if CameraCaptureProfile.resolvePreferredDevice(from: devices, preferredID: preferred) != nil {
                    send(.cameraRecovered)
                }
            }
        case .errorOccurred(let error):
            send(.cameraError(error))
        case .interruptionEnded:
            send(.cameraRecovered)
        }
    }

    private func restartCamera() {
        cameraTask?.cancel()
        let preferredID = settingsStore.configuration.selectedCameraID
        let monitorRef = monitor
        cameraTask = Task { [weak self] in
            await monitorRef.stop()
            guard !Task.isCancelled else { return }
            do {
                try await monitorRef.start(preferredCameraID: preferredID)
            } catch let error as PresenceError {
                await MainActor.run {
                    self?.send(.cameraError(error))
                }
            } catch {
                await MainActor.run {
                    self?.send(.cameraError(.cameraConfigurationFailed(error.localizedDescription)))
                }
            }
        }
    }

    private func execute(_ effects: [PresenceEffect]) {
        let config = settingsStore.configuration

        for effect in effects {
            switch effect {
            case .startCamera:
                cameraTask?.cancel()
                let preferredID = config.selectedCameraID
                let monitorRef = monitor
                cameraTask = Task { [weak self] in
                    do {
                        try await monitorRef.start(preferredCameraID: preferredID)
                    } catch let error as PresenceError {
                        await MainActor.run {
                            self?.send(.cameraError(error))
                        }
                    } catch {
                        await MainActor.run {
                            self?.send(.cameraError(.cameraConfigurationFailed(error.localizedDescription)))
                        }
                    }
                }

            case .stopCamera:
                cameraTask?.cancel()
                let monitorRef = monitor
                cameraTask = Task {
                    await monitorRef.stop()
                }

            case .startCountdownTicker:
                timer.startCountdownTicker(intervalSeconds: 1.0) { [weak self] in
                    guard let self else { return }
                    let idle = self.monitor.currentHIDIdleSeconds()
                    self.send(.countdownTick(hidIdleSeconds: idle))
                }

            case .stopCountdownTicker:
                timer.stopCountdownTicker()

            case .schedulePauseResume(let until):
                timer.schedulePauseResume(until: until, now: clock.now) { [weak self] in
                    self?.send(.pauseTimerExpired)
                }

            case .cancelPauseResume:
                timer.cancelPauseResume()

            case .scheduleStartupGrace(let seconds):
                timer.scheduleStartupGrace(seconds: seconds) { [weak self] in
                    guard let self else { return }
                    let idle = self.monitor.currentHIDIdleSeconds()
                    self.send(.startupGraceElapsed(hidIdleSeconds: idle))
                }

            case .cancelStartupGrace:
                timer.cancelStartupGrace()

            case .startHIDFallbackTicker:
                timer.startHIDFallbackTicker(intervalSeconds: 5.0) { [weak self] in
                    guard let self else { return }
                    let idle = self.monitor.currentHIDIdleSeconds()
                    self.send(.hidFallbackTick(hidIdleSeconds: idle))
                }

            case .stopHIDFallbackTicker:
                timer.stopHIDFallbackTicker()

            case .triggerScreenLock:
                if isDryRunLockEnabled {
                    dryRunLockCount += 1
                    lastDryRunLockAt = clock.now
                    if config.showDesktopNotifications {
                        let dispatcher = notificationDispatcher
                        let sound = config.enableSoundNotifications
                        Task {
                            await dispatcher.notifyDryRunLockSimulated(soundEnabled: sound)
                        }
                    }
                    send(.dryRunLockSimulated)
                    continue
                }
                lockTask?.cancel()
                let method = config.screenLockMethod
                let controller = screenLockController
                lockTask = Task { [weak self] in
                    let result = await controller.lockScreen(method: method)
                    await MainActor.run {
                        switch result {
                        case .success:
                            self?.send(.lockSucceeded)
                        case .failure(let error):
                            self?.send(.lockFailed(error))
                        }
                    }
                }

            case .notifyImminentLock(let remainingSeconds):
                guard config.showDesktopNotifications else { continue }
                let dispatcher = notificationDispatcher
                let sound = config.enableSoundNotifications
                Task {
                    await dispatcher.notifyImminentLock(remainingSeconds: remainingSeconds, soundEnabled: sound)
                }

            case .notifyError(let error):
                guard config.showDesktopNotifications else { continue }
                let dispatcher = notificationDispatcher
                let sound = config.enableSoundNotifications
                Task {
                    await dispatcher.notifyError(error, soundEnabled: sound)
                }

            case .notifyRecovered:
                guard config.showDesktopNotifications else { continue }
                let dispatcher = notificationDispatcher
                let sound = config.enableSoundNotifications
                Task {
                    await dispatcher.notifyCameraRecovered(soundEnabled: sound)
                }

            case .recordDiagnostic(let category, let message):
                activityStore.record(category: category, message: message, timestamp: clock.now)
            }
        }
    }
}
