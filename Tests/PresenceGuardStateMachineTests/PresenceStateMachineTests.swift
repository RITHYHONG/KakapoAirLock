import Foundation
import Testing
@testable import PresenceGuardCore

@Suite("Presence State Machine Exhaustive Tests")
struct PresenceStateMachineTests {
    private let baseDate = Date(timeIntervalSince1970: 1_760_000_000)

    private func makeDetection(
        faceDetected: Bool,
        monotonic: TimeInterval,
        confidence: Float = 0.85,
        isLowLight: Bool = false,
        error: PresenceError? = nil
    ) -> DetectionResult {
        DetectionResult(
            timestamp: baseDate.addingTimeInterval(monotonic),
            monotonicTimestamp: monotonic,
            faceDetected: faceDetected,
            faceCount: faceDetected ? 1 : 0,
            maxConfidence: faceDetected ? confidence : 0,
            largestFaceRelativeArea: faceDetected ? 0.12 : 0,
            ambientLuminance: isLowLight ? 0.08 : 0.65,
            isLowLight: isLowLight,
            processingLatencyMs: 4.5,
            error: error
        )
    }

    @Test("Normal lifecycle: Start -> Initializing -> Present -> Debounce -> PossiblyAway -> Locking -> Locked -> Unlock -> Initializing")
    func fullHappyPathLifecycle() {
        var config = PresenceConfiguration.default
        config.absenceTimeout = .thirtySeconds
        config.absenceDebounceSeconds = 3.0
        config.supplementaryActivityMode = .disabled

        var sm = PresenceStateMachine(configuration: config, initialState: .paused(until: nil))

        // 1. Start monitoring -> Initializing
        let t1 = sm.handle(.startMonitoring, monotonicNow: 0, wallNow: baseDate)
        #expect(t1.newState == .initializing)
        #expect(t1.effects.contains(.startCamera))

        // 2. First face detected -> Present
        let t2 = sm.handle(.detectionReceived(makeDetection(faceDetected: true, monotonic: 1), hidIdleSeconds: nil), monotonicNow: 1, wallNow: baseDate.addingTimeInterval(1))
        #expect(t2.newState == .present)
        #expect(t2.effects.contains(.cancelStartupGrace))

        // 3. Single dropped frame -> stays Present (debounce prevents jitter)
        let t3 = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 3), hidIdleSeconds: nil), monotonicNow: 3, wallNow: baseDate.addingTimeInterval(3))
        #expect(t3.newState == .present)

        // 4. Second miss still below 3s debounce -> stays Present
        let t4 = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 5), hidIdleSeconds: nil), monotonicNow: 5, wallNow: baseDate.addingTimeInterval(5))
        #expect(t4.newState == .present)

        // 5. Miss after 3s elapsed -> enters Possibly Away with full 30s countdown
        let t5 = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 6.5), hidIdleSeconds: nil), monotonicNow: 6.5, wallNow: baseDate.addingTimeInterval(6.5))
        #expect(t5.newState == .possiblyAway(elapsed: 0, remaining: 30))
        #expect(t5.effects.contains(.startCountdownTicker))

        // 6. Countdown ticks down to imminent threshold (<= 7.5s for 30s timeout)
        let t6 = sm.handle(.countdownTick(hidIdleSeconds: nil), monotonicNow: 29.5, wallNow: baseDate.addingTimeInterval(29.5))
        #expect(t6.newState == .possiblyAway(elapsed: 23.0, remaining: 7.0))
        #expect(t6.effects.contains(.notifyImminentLock(remainingSeconds: 7.0)))

        // 7. Next tick does NOT duplicate imminent lock notification
        let t7 = sm.handle(.countdownTick(hidIdleSeconds: nil), monotonicNow: 31.5, wallNow: baseDate.addingTimeInterval(31.5))
        #expect(t7.newState == .possiblyAway(elapsed: 25.0, remaining: 5.0))
        #expect(!t7.effects.contains(where: { if case .notifyImminentLock = $0 { return true }; return false }))

        // 8. Countdown expires -> Locking (triggers screen lock ONCE, stops camera)
        let t8 = sm.handle(.countdownTick(hidIdleSeconds: nil), monotonicNow: 36.5, wallNow: baseDate.addingTimeInterval(36.5))
        #expect(t8.newState == .locking)
        #expect(t8.effects.contains(.triggerScreenLock))
        #expect(t8.effects.contains(.stopCamera))
        #expect(t8.effects.contains(.stopCountdownTicker))

        // 9. Lock succeeds -> Locked
        let t9 = sm.handle(.lockSucceeded, monotonicNow: 37.0, wallNow: baseDate.addingTimeInterval(37.0))
        #expect(t9.newState == .locked)

        // 10. Session unlocked -> resumes Initializing automatically
        let t10 = sm.handle(.sessionUnlocked, monotonicNow: 100.0, wallNow: baseDate.addingTimeInterval(100.0))
        #expect(t10.newState == .initializing)
        #expect(t10.effects.contains(.startCamera))
    }

    @Test("Returning face during Possibly Away cancels countdown with confirmation hysteresis")
    func faceReturnCancelsCountdownWithHysteresis() {
        var config = PresenceConfiguration.default
        config.absenceTimeout = .oneMinute
        config.absenceDebounceSeconds = 2.0
        config.presenceConfirmationFrames = 2
        config.supplementaryActivityMode = .disabled

        var sm = PresenceStateMachine(configuration: config, initialState: .present)

        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 0), hidIdleSeconds: nil), monotonicNow: 0, wallNow: baseDate)
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 2.5), hidIdleSeconds: nil), monotonicNow: 2.5, wallNow: baseDate.addingTimeInterval(2.5))
        #expect(sm.state == .possiblyAway(elapsed: 0, remaining: 60))

        // Tick 10 seconds into countdown
        _ = sm.handle(.countdownTick(hidIdleSeconds: nil), monotonicNow: 12.5, wallNow: baseDate.addingTimeInterval(12.5))
        #expect(sm.state == .possiblyAway(elapsed: 10, remaining: 50))

        // First face hit with confirmationFrames = 2 does NOT cancel yet (prevents single-frame flicker reset)
        let firstHit = sm.handle(.detectionReceived(makeDetection(faceDetected: true, monotonic: 13.5), hidIdleSeconds: nil), monotonicNow: 13.5, wallNow: baseDate.addingTimeInterval(13.5))
        #expect(firstHit.newState == .possiblyAway(elapsed: 10, remaining: 50))

        // Second consecutive face hit confirms user returned and cancels countdown
        let secondHit = sm.handle(.detectionReceived(makeDetection(faceDetected: true, monotonic: 14.5), hidIdleSeconds: nil), monotonicNow: 14.5, wallNow: baseDate.addingTimeInterval(14.5))
        #expect(secondHit.newState == .present)
        #expect(secondHit.effects.contains(.stopCountdownTicker))
    }

    @Test("Supplementary keyboard/mouse grace extension defers absence BUT cannot override indefinitely")
    func hidGraceExtensionIsStrictlyBounded() {
        var config = PresenceConfiguration.default
        config.absenceTimeout = .thirtySeconds
        config.absenceDebounceSeconds = 2.0
        config.supplementaryActivityMode = .graceExtension
        config.maxActivityOverrideSeconds = 30.0
        config.recentActivityThresholdSeconds = 5.0

        var sm = PresenceStateMachine(configuration: config, initialState: .present)

        // User typing while looking away at t=0, t=10, t=25 -> stays Present (bounded override active)
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 0), hidIdleSeconds: 0.5), monotonicNow: 0, wallNow: baseDate)
        #expect(sm.state == .present)
        #expect(sm.isActivityOverrideActive == true)

        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 25), hidIdleSeconds: 1.0), monotonicNow: 25, wallNow: baseDate.addingTimeInterval(25))
        #expect(sm.state == .present)
        #expect(sm.isActivityOverrideActive == true)

        // At t=31 (> maxActivityOverrideSeconds = 30), even with fresh mouse jiggling (hidIdle=0.1s), override expires!
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 31), hidIdleSeconds: 0.1), monotonicNow: 31, wallNow: baseDate.addingTimeInterval(31))
        #expect(sm.isActivityOverrideExhausted == true)

        // Debounce completes at t=33.5 -> enters Possibly Away despite mouse movement!
        let entered = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 33.5), hidIdleSeconds: 0.1), monotonicNow: 33.5, wallNow: baseDate.addingTimeInterval(33.5))
        #expect(entered.newState == .possiblyAway(elapsed: 0, remaining: 30))
    }

    @Test("PauseCountdown supplementary mode pauses countdown only up to maxActivityOverrideSeconds")
    func hidPauseCountdownModeIsStrictlyBounded() {
        var config = PresenceConfiguration.default
        config.absenceTimeout = .thirtySeconds
        config.absenceDebounceSeconds = 1.0
        config.supplementaryActivityMode = .pauseCountdown
        config.maxActivityOverrideSeconds = 15.0
        config.recentActivityThresholdSeconds = 5.0

        var sm = PresenceStateMachine(configuration: config, initialState: .present)

        // Enter Possibly Away
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 0), hidIdleSeconds: 10), monotonicNow: 0, wallNow: baseDate)
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 2), hidIdleSeconds: 10), monotonicNow: 2, wallNow: baseDate.addingTimeInterval(2))
        #expect(sm.state == .possiblyAway(elapsed: 0, remaining: 30))

        // Active mouse/keyboard pauses countdown for 10s (under 15s cap)
        _ = sm.handle(.countdownTick(hidIdleSeconds: 0.5), monotonicNow: 12, wallNow: baseDate.addingTimeInterval(12))
        #expect(sm.state == .possiblyAway(elapsed: 0, remaining: 30))

        // Another 6s hits 16s >= 15s cap -> next tick resumes draining countdown even with active HID
        _ = sm.handle(.countdownTick(hidIdleSeconds: 0.5), monotonicNow: 18, wallNow: baseDate.addingTimeInterval(18))
        _ = sm.handle(.countdownTick(hidIdleSeconds: 0.5), monotonicNow: 28, wallNow: baseDate.addingTimeInterval(28))
        #expect(sm.state == .possiblyAway(elapsed: 10, remaining: 20))
        #expect(sm.isActivityOverrideExhausted == true)
    }

    @Test("Temporary pause stops camera and automatically resumes on expiry, respecting lock state")
    func temporaryPauseAndResumeBehavior() {
        var sm = PresenceStateMachine(configuration: .default, initialState: .present)
        let resumeAt = baseDate.addingTimeInterval(300)

        let paused = sm.handle(.pause(until: resumeAt), monotonicNow: 10, wallNow: baseDate)
        #expect(paused.newState == .paused(until: resumeAt))
        #expect(paused.effects.contains(.stopCamera))
        #expect(paused.effects.contains(.schedulePauseResume(until: resumeAt)))

        // Timer expires while unlocked -> resumes Initializing
        let resumed = sm.handle(.pauseTimerExpired, monotonicNow: 310, wallNow: resumeAt)
        #expect(resumed.newState == .initializing)
        #expect(resumed.effects.contains(.startCamera))

        // Pause again, then lock screen before pause expires -> pause expiry must NOT turn camera on while locked
        let resumeAt2 = resumeAt.addingTimeInterval(300)
        _ = sm.handle(.pause(until: resumeAt2), monotonicNow: 320, wallNow: resumeAt.addingTimeInterval(10))
        _ = sm.handle(.sessionLocked, monotonicNow: 350, wallNow: resumeAt.addingTimeInterval(40))
        #expect(sm.state == .locked)

        let expiredWhileLocked = sm.handle(.pauseTimerExpired, monotonicNow: 620, wallNow: resumeAt2)
        #expect(expiredWhileLocked.newState == .locked)
        #expect(!expiredWhileLocked.effects.contains(.startCamera))

        // Once unlocked after pause expired, monitoring resumes cleanly
        let unlocked = sm.handle(.sessionUnlocked, monotonicNow: 650, wallNow: resumeAt2.addingTimeInterval(30))
        #expect(unlocked.newState == .initializing)
        #expect(unlocked.effects.contains(.startCamera))
    }

    @Test("Camera errors fail safely without locking by default, and auto-recover when camera returns")
    func safeFailureAndRecoveryOnCameraErrors() {
        var config = PresenceConfiguration.default
        config.cameraErrorFallback = .pauseAndNotify

        var sm = PresenceStateMachine(configuration: config, initialState: .present)

        let errTransition = sm.handle(.cameraError(.cameraDisconnected), monotonicNow: 10, wallNow: baseDate)
        #expect(errTransition.newState == .error(.cameraDisconnected))
        #expect(errTransition.effects.contains(.stopCamera))
        #expect(errTransition.effects.contains(.notifyError(.cameraDisconnected)))
        #expect(!errTransition.effects.contains(.triggerScreenLock))

        // Camera reconnects -> auto-recovers
        let recovered = sm.handle(.cameraRecovered, monotonicNow: 25, wallNow: baseDate.addingTimeInterval(15))
        #expect(recovered.newState == .initializing)
        #expect(recovered.effects.contains(.startCamera))
        #expect(recovered.effects.contains(.notifyRecovered))
    }

    @Test("Opt-in HID fallback locks only after full inactivity timeout during camera outage")
    func optInHIDFallbackLocksOnlyOnProlongedInactivity() {
        var config = PresenceConfiguration.default
        config.absenceTimeout = .oneMinute
        config.cameraErrorFallback = .hidInactivityFallback

        var sm = PresenceStateMachine(configuration: config, initialState: .present)

        let err = sm.handle(.cameraError(.cameraOccupiedByAnotherApp), monotonicNow: 10, wallNow: baseDate)
        #expect(err.newState == .error(.cameraOccupiedByAnotherApp))
        #expect(err.effects.contains(.startHIDFallbackTicker))
        #expect(sm.isHIDFallbackActive == true)

        // User still active (idle 5s < 60s) -> does NOT lock
        let activeTick = sm.handle(.hidFallbackTick(hidIdleSeconds: 5.0), monotonicNow: 30, wallNow: baseDate.addingTimeInterval(20))
        #expect(activeTick.newState == .error(.cameraOccupiedByAnotherApp))
        #expect(!activeTick.effects.contains(.triggerScreenLock))

        // User genuinely idle >= 60s -> locks safely
        let idleTick = sm.handle(.hidFallbackTick(hidIdleSeconds: 65.0), monotonicNow: 90, wallNow: baseDate.addingTimeInterval(80))
        #expect(idleTick.newState == .locking)
        #expect(idleTick.effects.contains(.triggerScreenLock))
    }

    @Test("No face detected during initial startup enters Possibly Away rather than locking immediately")
    func noFaceOnStartupEntersPossiblyAwaySafely() {
        var config = PresenceConfiguration.default
        config.absenceTimeout = .oneMinute
        config.supplementaryActivityMode = .disabled

        var sm = PresenceStateMachine(configuration: config, initialState: .paused(until: nil))
        _ = sm.handle(.startMonitoring, monotonicNow: 0, wallNow: baseDate)
        #expect(sm.state == .initializing)

        let graceElapsed = sm.handle(.startupGraceElapsed(hidIdleSeconds: nil), monotonicNow: 5, wallNow: baseDate.addingTimeInterval(5))
        #expect(graceElapsed.newState == .possiblyAway(elapsed: 0, remaining: 60))
        #expect(!graceElapsed.effects.contains(.triggerScreenLock))
    }

    @Test("Repeated Vision errors fail safely after threshold without locking")
    func repeatedVisionErrorsFailSafely() {
        var sm = PresenceStateMachine(configuration: .default, initialState: .present)
        let visionErr = PresenceError.visionDetectionFailed("Backend failure")

        // Errors 1 & 2 tolerated as transient
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 1, error: visionErr), hidIdleSeconds: nil), monotonicNow: 1, wallNow: baseDate)
        #expect(sm.state == .present)
        _ = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 3, error: visionErr), hidIdleSeconds: nil), monotonicNow: 3, wallNow: baseDate.addingTimeInterval(2))
        #expect(sm.state == .present)

        // 3rd consecutive error transitions safely to .error without locking
        let third = sm.handle(.detectionReceived(makeDetection(faceDetected: false, monotonic: 5, error: visionErr), hidIdleSeconds: nil), monotonicNow: 5, wallNow: baseDate.addingTimeInterval(4))
        #expect(third.newState == .error(visionErr))
        #expect(third.effects.contains(.stopCamera))
        #expect(!third.effects.contains(.triggerScreenLock))
    }

    @Test("Sleep releases camera and Wake checks lock status before resuming")
    func sleepAndWakeLifecycle() {
        var sm = PresenceStateMachine(configuration: .default, initialState: .present)

        let sleep = sm.handle(.systemWillSleep, monotonicNow: 10, wallNow: baseDate)
        #expect(sleep.effects.contains(.stopCamera))

        // Wake while screen locked -> enters .locked, camera stays off
        let wakeLocked = sm.handle(.systemDidWake(isScreenLocked: true), monotonicNow: 100, wallNow: baseDate.addingTimeInterval(90))
        #expect(wakeLocked.newState == .locked)
        #expect(!wakeLocked.effects.contains(.startCamera))

        // User unlocks -> resumes monitoring
        let unlock = sm.handle(.sessionUnlocked, monotonicNow: 110, wallNow: baseDate.addingTimeInterval(100))
        #expect(unlock.newState == .initializing)
        #expect(unlock.effects.contains(.startCamera))
    }

    @Test("Screen lock failure enters error state without triggering infinite retry loop")
    func lockFailureHandledGracefully() {
        var sm = PresenceStateMachine(configuration: .default, initialState: .locking)
        let failure = PresenceError.screenLockFailed("pmset exited with code 1")

        let transition = sm.handle(.lockFailed(failure), monotonicNow: 10, wallNow: baseDate)
        #expect(transition.newState == .error(failure))
        #expect(transition.effects.contains(.notifyError(failure)))
        #expect(!transition.effects.contains(.triggerScreenLock))
    }

    @Test("Dry-Run lock simulation exits locking cleanly into paused and releases camera")
    func dryRunSimulationExitsLockingSafely() {
        var sm = PresenceStateMachine(configuration: .default, initialState: .locking)

        let transition = sm.handle(.dryRunLockSimulated, monotonicNow: 10, wallNow: baseDate)
        #expect(transition.newState == .paused(until: nil))
        #expect(transition.effects.contains(.stopCamera))
        #expect(transition.effects.contains(.stopCountdownTicker))
        #expect(!transition.effects.contains(.triggerScreenLock))
    }
}
