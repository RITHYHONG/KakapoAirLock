import Foundation

/// Event-driven timers for PresenceGuard.
/// Ensures ZERO periodic polling runs while the user is present, paused, or locked.
@MainActor
public final class AbsenceTimer {
    private var countdownTask: Task<Void, Never>?
    private var pauseResumeTask: Task<Void, Never>?
    private var startupGraceTask: Task<Void, Never>?
    private var hidFallbackTask: Task<Void, Never>?

    public init() {}

    deinit {
        countdownTask?.cancel()
        pauseResumeTask?.cancel()
        startupGraceTask?.cancel()
        hidFallbackTask?.cancel()
    }

    public var isCountdownRunning: Bool { countdownTask != nil }
    public var isPauseResumeScheduled: Bool { pauseResumeTask != nil }
    public var isStartupGraceScheduled: Bool { startupGraceTask != nil }
    public var isHIDFallbackRunning: Bool { hidFallbackTask != nil }

    /// Runs a 1-second tick ONLY while an absence countdown is active.
    public func startCountdownTicker(intervalSeconds: TimeInterval = 1.0, onTick: @escaping @MainActor () -> Void) {
        stopCountdownTicker()
        let nanos = UInt64(max(0.2, intervalSeconds) * 1_000_000_000)
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled, self != nil else { break }
                onTick()
            }
        }
    }

    public func stopCountdownTicker() {
        countdownTask?.cancel()
        countdownTask = nil
    }

    /// Schedules a single one-shot resume timer when monitoring is temporarily paused.
    public func schedulePauseResume(until targetDate: Date, now: Date = Date(), onExpire: @escaping @MainActor () -> Void) {
        cancelPauseResume()
        let delay = max(0.05, targetDate.timeIntervalSince(now))
        let nanos = UInt64(delay * 1_000_000_000)
        pauseResumeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            self.pauseResumeTask = nil
            onExpire()
        }
    }

    public func cancelPauseResume() {
        pauseResumeTask?.cancel()
        pauseResumeTask = nil
    }

    /// Schedules a single one-shot startup grace deadline after camera initialization.
    public func scheduleStartupGrace(seconds: TimeInterval, onExpire: @escaping @MainActor () -> Void) {
        cancelStartupGrace()
        let nanos = UInt64(max(0.1, seconds) * 1_000_000_000)
        startupGraceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            self.startupGraceTask = nil
            onExpire()
        }
    }

    public func cancelStartupGrace() {
        startupGraceTask?.cancel()
        startupGraceTask = nil
    }

    /// Runs a low-frequency (5s) HID idle check ONLY when opt-in camera-error fallback is active.
    public func startHIDFallbackTicker(intervalSeconds: TimeInterval = 5.0, onTick: @escaping @MainActor () -> Void) {
        stopHIDFallbackTicker()
        let nanos = UInt64(max(0.5, intervalSeconds) * 1_000_000_000)
        hidFallbackTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled, self != nil else { break }
                onTick()
            }
        }
    }

    public func stopHIDFallbackTicker() {
        hidFallbackTask?.cancel()
        hidFallbackTask = nil
    }

    public func cancelAll() {
        stopCountdownTicker()
        cancelPauseResume()
        cancelStartupGrace()
        stopHIDFallbackTicker()
    }
}
