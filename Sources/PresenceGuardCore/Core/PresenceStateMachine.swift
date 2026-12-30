import Foundation

/// Inputs driving the pure `PresenceStateMachine`.
public enum PresenceInput: Equatable, Sendable {
    case startMonitoring
    case stopMonitoring
    case pause(until: Date?)
    case resume
    case pauseTimerExpired
    case detectionReceived(DetectionResult, hidIdleSeconds: TimeInterval?)
    case countdownTick(hidIdleSeconds: TimeInterval?)
    case startupGraceElapsed(hidIdleSeconds: TimeInterval?)
    case hidFallbackTick(hidIdleSeconds: TimeInterval?)
    case lockSucceeded
    case lockFailed(PresenceError)
    case dryRunLockSimulated
    case sessionLocked
    case sessionUnlocked
    case systemWillSleep
    case systemDidWake(isScreenLocked: Bool)
    case cameraError(PresenceError)
    case cameraRecovered
    case configurationUpdated(PresenceConfiguration)
}

/// Side effects requested by the state machine and executed by `PresenceCoordinator`.
public enum PresenceEffect: Equatable, Sendable {
    case startCamera
    case stopCamera
    case startCountdownTicker
    case stopCountdownTicker
    case schedulePauseResume(until: Date)
    case cancelPauseResume
    case scheduleStartupGrace(seconds: TimeInterval)
    case cancelStartupGrace
    case startHIDFallbackTicker
    case stopHIDFallbackTicker
    case triggerScreenLock
    case notifyImminentLock(remainingSeconds: TimeInterval)
    case notifyError(PresenceError)
    case notifyRecovered
    case recordDiagnostic(DiagnosticEventCategory, String)
}

public struct StateTransitionResult: Equatable, Sendable {
    public let previousState: PresenceState
    public let newState: PresenceState
    public let effects: [PresenceEffect]

    public init(previousState: PresenceState, newState: PresenceState, effects: [PresenceEffect]) {
        self.previousState = previousState
        self.newState = newState
        self.effects = effects
    }
}

/// Deterministic, side-effect-free presence state machine with debounce, hysteresis,
/// bounded keyboard/mouse grace extension, safe error fallbacks, and session lifecycle handling.
public struct PresenceStateMachine: Sendable {
    public private(set) var state: PresenceState
    public private(set) var configuration: PresenceConfiguration

    /// Whether the most recent countdown was paused by supplementary keyboard/mouse activity.
    public private(set) var isActivityOverrideActive: Bool = false
    /// Whether the configured `maxActivityOverrideSeconds` cap has been exhausted since the last face sighting.
    public private(set) var isActivityOverrideExhausted: Bool = false
    /// Whether the last analyzed frame indicated low ambient light.
    public private(set) var isLowLightDetected: Bool = false
    /// Whether opt-in HID fallback mode is currently active during a camera outage.
    public private(set) var isHIDFallbackActive: Bool = false

    private var consecutiveMisses: Int = 0
    private var consecutivePresenceHits: Int = 0
    private var consecutiveVisionErrors: Int = 0
    private let maxConsecutiveVisionErrors: Int = 3

    private var firstMissMonotonic: TimeInterval?
    private var activityOverrideStartMonotonic: TimeInterval?
    private var totalCountdownPausedByActivity: TimeInterval = 0

    private var countdownElapsed: TimeInterval = 0
    private var lastCountdownTickMonotonic: TimeInterval?
    private var imminentWarningSent: Bool = false

    private var pausedUntilDate: Date?
    private var wasManuallyPaused: Bool = false
    private var wasActiveBeforeSleep: Bool = false
    private var lastError: PresenceError?

    public init(
        configuration: PresenceConfiguration = .default,
        initialState: PresenceState = .paused(until: nil)
    ) {
        self.configuration = configuration.validated()
        self.state = initialState
        if case .paused(let until) = initialState {
            self.pausedUntilDate = until
            self.wasManuallyPaused = (until == nil)
        }
    }

    /// Processes a single event at `(monotonicNow, wallNow)` and returns the resulting state + effects.
    @discardableResult
    public mutating func handle(
        _ input: PresenceInput,
        monotonicNow: TimeInterval,
        wallNow: Date
    ) -> StateTransitionResult {
        let previous = state
        var effects: [PresenceEffect] = []

        switch input {
        case .startMonitoring:
            handleStartOrResume(wallNow: wallNow, effects: &effects, reason: "Monitoring started")

        case .stopMonitoring:
            wasManuallyPaused = true
            pausedUntilDate = nil
            wasActiveBeforeSleep = false
            resetDetectionTracking()
            stopActiveSubsystems(effects: &effects)
            state = .paused(until: nil)
            effects.append(.recordDiagnostic(.stateTransition, "Monitoring stopped by user"))

        case .pause(let until):
            wasManuallyPaused = (until == nil)
            pausedUntilDate = until
            wasActiveBeforeSleep = false
            resetDetectionTracking()
            stopActiveSubsystems(effects: &effects)
            state = .paused(until: until)
            if let until {
                effects.append(.schedulePauseResume(until: until))
                effects.append(.recordDiagnostic(.stateTransition, "Monitoring paused temporarily"))
            } else {
                effects.append(.cancelPauseResume)
                effects.append(.recordDiagnostic(.stateTransition, "Monitoring paused indefinitely"))
            }

        case .resume:
            handleStartOrResume(wallNow: wallNow, effects: &effects, reason: "Monitoring resumed")

        case .pauseTimerExpired:
            pausedUntilDate = nil
            wasManuallyPaused = false
            if case .locked = state {
                // Stay locked; resume automatically once the user unlocks macOS.
                effects.append(.recordDiagnostic(.stateTransition, "Temporary pause expired while screen locked"))
            } else if case .paused = state {
                handleStartOrResume(wallNow: wallNow, effects: &effects, reason: "Temporary pause expired; resuming monitoring")
            }

        case .detectionReceived(let result, let hidIdle):
            handleDetection(result, hidIdleSeconds: hidIdle, monotonicNow: monotonicNow, effects: &effects)

        case .countdownTick(let hidIdle):
            handleCountdownTick(hidIdleSeconds: hidIdle, monotonicNow: monotonicNow, effects: &effects)

        case .startupGraceElapsed(let hidIdle):
            handleStartupGraceElapsed(hidIdleSeconds: hidIdle, monotonicNow: monotonicNow, effects: &effects)

        case .hidFallbackTick(let hidIdle):
            handleHIDFallbackTick(hidIdleSeconds: hidIdle, effects: &effects)

        case .lockSucceeded:
            if case .locking = state {
                enterLockedState(effects: &effects, reason: "Screen lock verified")
            }

        case .lockFailed(let error):
            if case .locking = state {
                resetDetectionTracking()
                stopActiveSubsystems(effects: &effects)
                lastError = error
                state = .error(error)
                effects.append(.notifyError(error))
                effects.append(.recordDiagnostic(.screenLock, "Screen lock failed: \(error.localizedDescription)"))
            }

        case .dryRunLockSimulated:
            if case .locking = state {
                wasManuallyPaused = false
                pausedUntilDate = nil
                resetDetectionTracking()
                stopActiveSubsystems(effects: &effects)
                state = .paused(until: nil)
                effects.append(.recordDiagnostic(.screenLock, "Dry-Run: simulated screen lock completed; monitoring paused to prevent repeat triggers"))
            }

        case .sessionLocked:
            if state != .locked {
                enterLockedState(effects: &effects, reason: "macOS session locked")
            }

        case .sessionUnlocked:
            handleSessionUnlocked(wallNow: wallNow, effects: &effects)

        case .systemWillSleep:
            handleSystemWillSleep(effects: &effects)

        case .systemDidWake(let isScreenLocked):
            handleSystemDidWake(isScreenLocked: isScreenLocked, wallNow: wallNow, effects: &effects)

        case .cameraError(let error):
            handleCameraError(error, effects: &effects)

        case .cameraRecovered:
            handleCameraRecovered(effects: &effects)

        case .configurationUpdated(let newConfig):
            let validated = newConfig.validated()
            let previousTimeout = configuration.absenceTimeout
            configuration = validated
            if case .possiblyAway = state, validated.absenceTimeout != previousTimeout {
                let remaining = max(0, validated.absenceTimeout.seconds - countdownElapsed)
                if remaining <= 0 {
                    triggerLockSequence(effects: &effects, reason: "Updated absence timeout already exceeded")
                } else {
                    state = .possiblyAway(elapsed: countdownElapsed, remaining: remaining)
                }
            }
        }

        return StateTransitionResult(previousState: previous, newState: state, effects: effects)
    }

    // MARK: - Private Transition Helpers

    private mutating func handleStartOrResume(
        wallNow: Date,
        effects: inout [PresenceEffect],
        reason: String,
        allowExitFromLocked: Bool = false
    ) {
        if case .locked = state, !allowExitFromLocked {
            wasManuallyPaused = false
            pausedUntilDate = nil
            return
        }
        wasManuallyPaused = false
        pausedUntilDate = nil
        lastError = nil
        isHIDFallbackActive = false
        resetDetectionTracking()
        effects.append(.cancelPauseResume)
        effects.append(.stopCountdownTicker)
        effects.append(.stopHIDFallbackTicker)
        state = .initializing
        effects.append(.startCamera)
        effects.append(.scheduleStartupGrace(seconds: configuration.startupGraceSeconds))
        effects.append(.recordDiagnostic(.stateTransition, reason))
    }

    private mutating func handleDetection(
        _ result: DetectionResult,
        hidIdleSeconds: TimeInterval?,
        monotonicNow: TimeInterval,
        effects: inout [PresenceEffect]
    ) {
        guard state.isCameraRequired else { return }

        isLowLightDetected = result.isLowLight

        if let visionError = result.error {
            consecutiveVisionErrors += 1
            if consecutiveVisionErrors >= maxConsecutiveVisionErrors {
                resetDetectionTracking()
                stopActiveSubsystems(effects: &effects)
                lastError = visionError
                state = .error(visionError)
                effects.append(.notifyError(visionError))
                effects.append(.recordDiagnostic(.camera, "Repeated Vision detection failures; monitoring paused safely"))
            }
            return
        }
        consecutiveVisionErrors = 0

        if result.faceDetected {
            handleFacePresent(effects: &effects)
        } else {
            handleFaceAbsent(hidIdleSeconds: hidIdleSeconds, monotonicNow: monotonicNow, effects: &effects)
        }
    }

    private mutating func handleFacePresent(effects: inout [PresenceEffect]) {
        consecutiveMisses = 0
        firstMissMonotonic = nil
        activityOverrideStartMonotonic = nil
        isActivityOverrideActive = false
        isActivityOverrideExhausted = false

        switch state {
        case .initializing:
            consecutivePresenceHits += 1
            if consecutivePresenceHits >= configuration.presenceConfirmationFrames {
                consecutivePresenceHits = 0
                effects.append(.cancelStartupGrace)
                state = .present
                effects.append(.recordDiagnostic(.stateTransition, "Initial presence confirmed"))
            }

        case .present:
            consecutivePresenceHits = 0

        case .possiblyAway:
            consecutivePresenceHits += 1
            if consecutivePresenceHits >= configuration.presenceConfirmationFrames {
                consecutivePresenceHits = 0
                countdownElapsed = 0
                lastCountdownTickMonotonic = nil
                totalCountdownPausedByActivity = 0
                imminentWarningSent = false
                effects.append(.stopCountdownTicker)
                state = .present
                effects.append(.recordDiagnostic(.stateTransition, "User returned; absence countdown cancelled"))
            }

        case .away, .locking, .locked, .paused, .error:
            break
        }
    }

    private mutating func handleFaceAbsent(
        hidIdleSeconds: TimeInterval?,
        monotonicNow: TimeInterval,
        effects: inout [PresenceEffect]
    ) {
        consecutivePresenceHits = 0

        switch state {
        case .initializing:
            // Startup grace timer governs transitioning out of .initializing when no face is seen at launch.
            return

        case .present:
            if shouldDeferViaGraceExtension(hidIdleSeconds: hidIdleSeconds, monotonicNow: monotonicNow) {
                firstMissMonotonic = nil
                consecutiveMisses = 0
                return
            }

            if firstMissMonotonic == nil {
                firstMissMonotonic = monotonicNow
            }
            consecutiveMisses += 1

            let missElapsed = monotonicNow - (firstMissMonotonic ?? monotonicNow)
            let requiredMisses = 2
            if consecutiveMisses >= requiredMisses && missElapsed >= configuration.absenceDebounceSeconds {
                beginPossiblyAwayCountdown(monotonicNow: monotonicNow, effects: &effects)
            }

        case .possiblyAway:
            // Countdown advances primarily on `.countdownTick` so timing stays smooth and deterministic.
            break

        case .away, .locking, .locked, .paused, .error:
            break
        }
    }

    private mutating func handleStartupGraceElapsed(
        hidIdleSeconds: TimeInterval?,
        monotonicNow: TimeInterval,
        effects: inout [PresenceEffect]
    ) {
        guard case .initializing = state else { return }

        if configuration.supplementaryActivityMode != .disabled,
           isRecentHIDActivity(hidIdleSeconds)
        {
            // User is actively typing/mousing during startup without face in view; start bounded override window.
            activityOverrideStartMonotonic = monotonicNow
            isActivityOverrideActive = true
            isActivityOverrideExhausted = false
            state = .present
            effects.append(.recordDiagnostic(.stateTransition, "Startup grace ended with active HID input; entering Present (bounded)"))
            return
        }

        beginPossiblyAwayCountdown(monotonicNow: monotonicNow, effects: &effects)
        effects.append(.recordDiagnostic(.stateTransition, "No face detected during startup grace; starting absence countdown"))
    }

    private mutating func beginPossiblyAwayCountdown(
        monotonicNow: TimeInterval,
        effects: inout [PresenceEffect]
    ) {
        countdownElapsed = 0
        lastCountdownTickMonotonic = monotonicNow
        totalCountdownPausedByActivity = 0
        imminentWarningSent = false
        let remaining = configuration.absenceTimeout.seconds
        state = .possiblyAway(elapsed: 0, remaining: remaining)
        effects.append(.startCountdownTicker)
        effects.append(.recordDiagnostic(.stateTransition, "Entered Possibly Away (timeout \(configuration.absenceTimeout.displayName))"))
    }

    private mutating func handleCountdownTick(
        hidIdleSeconds: TimeInterval?,
        monotonicNow: TimeInterval,
        effects: inout [PresenceEffect]
    ) {
        guard case .possiblyAway = state else { return }

        let previousTick = lastCountdownTickMonotonic ?? monotonicNow
        let delta = max(0, monotonicNow - previousTick)
        lastCountdownTickMonotonic = monotonicNow

        if configuration.supplementaryActivityMode == .pauseCountdown,
           isRecentHIDActivity(hidIdleSeconds)
        {
            if totalCountdownPausedByActivity < configuration.maxActivityOverrideSeconds {
                totalCountdownPausedByActivity += delta
                isActivityOverrideActive = true
                isActivityOverrideExhausted = false
                let remaining = max(0, configuration.absenceTimeout.seconds - countdownElapsed)
                state = .possiblyAway(elapsed: countdownElapsed, remaining: remaining)
                return
            } else {
                isActivityOverrideActive = false
                isActivityOverrideExhausted = true
            }
        } else {
            isActivityOverrideActive = false
        }

        countdownElapsed += delta
        let remaining = max(0, configuration.absenceTimeout.seconds - countdownElapsed)

        if remaining <= 0 {
            triggerLockSequence(effects: &effects, reason: "Absence countdown expired")
            return
        }

        state = .possiblyAway(elapsed: countdownElapsed, remaining: remaining)

        if remaining <= configuration.imminentLockThresholdSeconds && !imminentWarningSent {
            imminentWarningSent = true
            effects.append(.notifyImminentLock(remainingSeconds: remaining))
        }
    }

    private mutating func handleHIDFallbackTick(
        hidIdleSeconds: TimeInterval?,
        effects: inout [PresenceEffect]
    ) {
        guard isHIDFallbackActive, case .error = state else { return }
        guard let idle = hidIdleSeconds else { return }

        if idle >= configuration.absenceTimeout.seconds {
            isHIDFallbackActive = false
            effects.append(.stopHIDFallbackTicker)
            triggerLockSequence(effects: &effects, reason: "Opt-in HID inactivity fallback timeout reached")
        }
    }

    private mutating func triggerLockSequence(
        effects: inout [PresenceEffect],
        reason: String
    ) {
        // Explicit logical progression through `.away` into `.locking`, ensuring lock fires once.
        state = .away
        effects.append(.stopCountdownTicker)
        effects.append(.cancelStartupGrace)
        effects.append(.stopCamera)
        state = .locking
        effects.append(.triggerScreenLock)
        effects.append(.recordDiagnostic(.screenLock, "\(reason); triggering native macOS screen lock"))
    }

    private mutating func enterLockedState(
        effects: inout [PresenceEffect],
        reason: String
    ) {
        resetDetectionTracking()
        isHIDFallbackActive = false
        effects.append(.stopCamera)
        effects.append(.stopCountdownTicker)
        effects.append(.cancelStartupGrace)
        effects.append(.stopHIDFallbackTicker)
        state = .locked
        effects.append(.recordDiagnostic(.stateTransition, reason))
    }

    private mutating func handleSessionUnlocked(
        wallNow: Date,
        effects: inout [PresenceEffect]
    ) {
        guard case .locked = state else { return }

        if let pausedUntil = pausedUntilDate {
            if pausedUntil > wallNow {
                state = .paused(until: pausedUntil)
                effects.append(.schedulePauseResume(until: pausedUntil))
                effects.append(.recordDiagnostic(.stateTransition, "Session unlocked while temporary pause still active"))
                return
            } else {
                pausedUntilDate = nil
            }
        }

        if wasManuallyPaused || !configuration.isMonitoringEnabled || !configuration.autoResumeAfterUnlock {
            state = .paused(until: nil)
            effects.append(.recordDiagnostic(.stateTransition, "Session unlocked; monitoring remains paused"))
            return
        }

        handleStartOrResume(
            wallNow: wallNow,
            effects: &effects,
            reason: "Session unlocked; resuming presence monitoring",
            allowExitFromLocked: true
        )
    }

    private mutating func handleSystemWillSleep(effects: inout [PresenceEffect]) {
        if case .locked = state {
            wasActiveBeforeSleep = !wasManuallyPaused && configuration.isMonitoringEnabled
            effects.append(.stopCamera)
            effects.append(.stopCountdownTicker)
            return
        }
        wasActiveBeforeSleep = state.isCameraRequired || isHIDFallbackActive
        resetDetectionTracking()
        isHIDFallbackActive = false
        effects.append(.stopCamera)
        effects.append(.stopCountdownTicker)
        effects.append(.cancelStartupGrace)
        effects.append(.stopHIDFallbackTicker)
        if state != .paused(until: pausedUntilDate) {
            state = .paused(until: pausedUntilDate)
        }
        effects.append(.recordDiagnostic(.lifecycle, "System going to sleep; camera released"))
    }

    private mutating func handleSystemDidWake(
        isScreenLocked: Bool,
        wallNow: Date,
        effects: inout [PresenceEffect]
    ) {
        if isScreenLocked {
            enterLockedState(effects: &effects, reason: "System woke with screen locked")
            return
        }

        if let pausedUntil = pausedUntilDate, pausedUntil > wallNow {
            state = .paused(until: pausedUntil)
            effects.append(.schedulePauseResume(until: pausedUntil))
            return
        }

        if wasActiveBeforeSleep && configuration.isMonitoringEnabled && !wasManuallyPaused {
            wasActiveBeforeSleep = false
            handleStartOrResume(wallNow: wallNow, effects: &effects, reason: "System woke; resuming monitoring")
        } else {
            effects.append(.recordDiagnostic(.lifecycle, "System woke; monitoring remains inactive"))
        }
    }

    private mutating func handleCameraError(
        _ error: PresenceError,
        effects: inout [PresenceEffect]
    ) {
        guard state != .locked else { return }
        if case .paused = state { return }

        resetDetectionTracking()
        effects.append(.stopCamera)
        effects.append(.stopCountdownTicker)
        effects.append(.cancelStartupGrace)
        lastError = error
        state = .error(error)
        effects.append(.notifyError(error))
        effects.append(.recordDiagnostic(.camera, "Safe failure on camera error: \(error.shortTitle)"))

        // Opt-in HID inactivity fallback for recoverable hardware unavailability (e.g., clamshell or Zoom).
        if configuration.cameraErrorFallback == .hidInactivityFallback && error.isAutoRecoverable {
            isHIDFallbackActive = true
            effects.append(.startHIDFallbackTicker)
            effects.append(.recordDiagnostic(.stateTransition, "Activated opt-in keyboard/mouse inactivity fallback"))
        } else {
            isHIDFallbackActive = false
            effects.append(.stopHIDFallbackTicker)
        }
    }

    private mutating func handleCameraRecovered(effects: inout [PresenceEffect]) {
        guard case .error(let currentError) = state, currentError.isAutoRecoverable else { return }
        guard configuration.isMonitoringEnabled && !wasManuallyPaused else { return }

        isHIDFallbackActive = false
        lastError = nil
        effects.append(.stopHIDFallbackTicker)
        effects.append(.notifyRecovered)
        state = .initializing
        effects.append(.startCamera)
        effects.append(.scheduleStartupGrace(seconds: configuration.startupGraceSeconds))
        effects.append(.recordDiagnostic(.camera, "Camera recovered; resuming face presence monitoring"))
    }

    private mutating func shouldDeferViaGraceExtension(
        hidIdleSeconds: TimeInterval?,
        monotonicNow: TimeInterval
    ) -> Bool {
        guard configuration.supplementaryActivityMode == .graceExtension else {
            isActivityOverrideActive = false
            return false
        }
        guard isRecentHIDActivity(hidIdleSeconds) else {
            isActivityOverrideActive = false
            return false
        }

        if activityOverrideStartMonotonic == nil {
            activityOverrideStartMonotonic = monotonicNow
        }

        let elapsedOverride = monotonicNow - (activityOverrideStartMonotonic ?? monotonicNow)
        if elapsedOverride < configuration.maxActivityOverrideSeconds {
            isActivityOverrideActive = true
            isActivityOverrideExhausted = false
            return true
        } else {
            isActivityOverrideActive = false
            isActivityOverrideExhausted = true
            return false
        }
    }

    private func isRecentHIDActivity(_ hidIdleSeconds: TimeInterval?) -> Bool {
        guard let idle = hidIdleSeconds else { return false }
        return idle <= configuration.recentActivityThresholdSeconds
    }

    private mutating func resetDetectionTracking() {
        consecutiveMisses = 0
        consecutivePresenceHits = 0
        consecutiveVisionErrors = 0
        firstMissMonotonic = nil
        activityOverrideStartMonotonic = nil
        totalCountdownPausedByActivity = 0
        countdownElapsed = 0
        lastCountdownTickMonotonic = nil
        imminentWarningSent = false
        isActivityOverrideActive = false
        isActivityOverrideExhausted = false
    }

    private mutating func stopActiveSubsystems(effects: inout [PresenceEffect]) {
        isHIDFallbackActive = false
        effects.append(.stopCamera)
        effects.append(.stopCountdownTicker)
        effects.append(.cancelStartupGrace)
        effects.append(.stopHIDFallbackTicker)
    }
}
