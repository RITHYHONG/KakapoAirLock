import Darwin
import Foundation
import os

/// Low-level strategy interface for locking the active macOS user session.
/// Isolated for dependency injection so automated tests NEVER lock the workstation.
public protocol ScreenLockExecuting: Sendable {
    var strategyName: String { get }
    func isAvailable() -> Bool
    func executeLock() throws
}

/// Primary direct-distribution macOS immediate lock mechanism using `SACLockScreenImmediate`
/// resolved dynamically from Apple's `login.framework` (dyld shared cache).
///
/// Guarantees:
/// - Immediately activates macOS Lock Screen without logging out, sleeping hardware, or simulating keys.
/// - Works regardless of the user's display-sleep password grace delay.
public final class LoginFrameworkLockExecutor: ScreenLockExecuting, Sendable {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/login.framework/Versions/A/login"
    private static let symbolName = "SACLockScreenImmediate"

    public let strategyName = "LoginFramework (SACLockScreenImmediate)"

    public init() {}

    /// Safely checks whether `SACLockScreenImmediate` can be resolved on this macOS version WITHOUT invoking it.
    public func isAvailable() -> Bool {
        guard let handle = dlopen(Self.frameworkPath, RTLD_LAZY | RTLD_NOLOAD)
                ?? dlopen(Self.frameworkPath, RTLD_LAZY)
        else {
            return false
        }
        defer { dlclose(handle) }
        return dlsym(handle, Self.symbolName) != nil
    }

    public func executeLock() throws {
        guard let handle = dlopen(Self.frameworkPath, RTLD_LAZY) else {
            throw PresenceError.screenLockFailed("Unable to open macOS login framework.")
        }
        defer { dlclose(handle) }

        guard let symbol = dlsym(handle, Self.symbolName) else {
            throw PresenceError.screenLockFailed("SACLockScreenImmediate symbol unavailable on this macOS version.")
        }

        typealias LockFunction = @convention(c) () -> Void
        let lockFn = unsafeBitCast(symbol, to: LockFunction.self)
        lockFn()
    }
}

/// Strictly public macOS lock/display-sleep executor backed by `/usr/bin/pmset displaysleepnow`.
/// Never logs out, shuts down, or restarts macOS.
public final class DisplaySleepLockExecutor: ScreenLockExecuting, Sendable {
    private static let pmsetPath = "/usr/bin/pmset"

    public let strategyName = "DisplaySleep (/usr/bin/pmset displaysleepnow)"

    public init() {}

    public func isAvailable() -> Bool {
        FileManager.default.isExecutableFile(atPath: Self.pmsetPath)
    }

    public func executeLock() throws {
        guard isAvailable() else {
            throw PresenceError.screenLockFailed("/usr/bin/pmset is not available.")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.pmsetPath)
        process.arguments = ["displaysleepnow"]

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw PresenceError.screenLockFailed("Failed to launch pmset: \(error.localizedDescription)")
        }

        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errorData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit code \(process.terminationStatus)"
            throw PresenceError.screenLockFailed("pmset displaysleepnow failed: \(message)")
        }
    }
}

/// Safeguarded native macOS screen lock orchestrator.
///
/// Safeguards:
/// 1. Pre-checks `SessionLockQuerying` so already-locked sessions are never locked again.
/// 2. Enforces single-flight execution so concurrent callers cannot double-fire lock commands.
/// 3. Enforces a cooldown window between lock attempts to prevent lock loops.
/// 4. Falls back cleanly from `SACLockScreenImmediate` to `pmset displaysleepnow` if needed.
/// 5. Verifies lock transition through supported macOS session state (`CGSession`).
public final class ScreenLockManager: ScreenLockControlling, @unchecked Sendable {
    private let immediateExecutor: any ScreenLockExecuting
    private let displaySleepExecutor: any ScreenLockExecuting
    private let sessionLockQuery: any SessionLockQuerying
    private let clock: any ClockProtocol
    private let cooldownSeconds: TimeInterval
    private let verificationTimeoutSeconds: TimeInterval
    private let verificationPollIntervalSeconds: TimeInterval

    private struct GuardState {
        var isLockInProgress: Bool = false
        var lastLockAttemptMonotonic: TimeInterval?
    }

    private let guardLock = OSAllocatedUnfairLock(initialState: GuardState())

    public init(
        immediateExecutor: any ScreenLockExecuting = LoginFrameworkLockExecutor(),
        displaySleepExecutor: any ScreenLockExecuting = DisplaySleepLockExecutor(),
        sessionLockQuery: any SessionLockQuerying = SessionStateMonitor(),
        clock: any ClockProtocol = SystemClock(),
        cooldownSeconds: TimeInterval = 10.0,
        verificationTimeoutSeconds: TimeInterval = 3.0,
        verificationPollIntervalSeconds: TimeInterval = 0.1
    ) {
        self.immediateExecutor = immediateExecutor
        self.displaySleepExecutor = displaySleepExecutor
        self.sessionLockQuery = sessionLockQuery
        self.clock = clock
        self.cooldownSeconds = max(0, cooldownSeconds)
        self.verificationTimeoutSeconds = max(0, verificationTimeoutSeconds)
        self.verificationPollIntervalSeconds = max(0.01, verificationPollIntervalSeconds)
    }

    public var isImmediateLockSupported: Bool {
        immediateExecutor.isAvailable()
    }

    public var isDisplaySleepSupported: Bool {
        displaySleepExecutor.isAvailable()
    }

    public func lockScreen(method: ScreenLockMethod) async -> Result<Void, PresenceError> {
        // Safeguard 1: Never trigger lock if macOS is already locked.
        if sessionLockQuery.isScreenCurrentlyLocked {
            return .success(())
        }

        let now = clock.monotonicSeconds

        // Safeguard 2 & 3: Single-flight + cooldown guard.
        let gateResult: Result<Void, PresenceError> = guardLock.withLock { state in
            if state.isLockInProgress {
                return .failure(.screenLockFailed("A screen lock action is already in progress."))
            }
            if let lastAttempt = state.lastLockAttemptMonotonic,
               (now - lastAttempt) < cooldownSeconds
            {
                return .failure(.screenLockFailed("Screen lock cooldown active; preventing duplicate lock trigger."))
            }
            state.isLockInProgress = true
            state.lastLockAttemptMonotonic = now
            return .success(())
        }

        if case .failure(let guardError) = gateResult {
            return .failure(guardError)
        }

        defer {
            guardLock.withLock { $0.isLockInProgress = false }
        }

        let executionOutcome = performLockExecution(method: method)
        switch executionOutcome {
        case .failure(let error):
            return .failure(error)

        case .success(let usedImmediateLock):
            if !usedImmediateLock {
                // Display sleep succeeds immediately even if macOS has a non-zero password grace delay.
                return .success(())
            }
            let verified = await verifyLockState()
            if verified {
                return .success(())
            }
            return .failure(.screenLockFailed("Lock command executed, but macOS session did not report locked state within timeout."))
        }
    }

    /// Returns `.success(true)` when immediate lock ran, `.success(false)` when display sleep fallback ran.
    private func performLockExecution(method: ScreenLockMethod) -> Result<Bool, PresenceError> {
        switch method {
        case .immediate:
            if immediateExecutor.isAvailable() {
                do {
                    try immediateExecutor.executeLock()
                    return .success(true)
                } catch {
                    // Graceful fallback to public `pmset displaysleepnow`
                    return executeDisplaySleepFallback(primaryError: error)
                }
            } else {
                return executeDisplaySleepFallback(primaryError: nil)
            }

        case .displaySleepOnly:
            do {
                try displaySleepExecutor.executeLock()
                return .success(false)
            } catch let error as PresenceError {
                return .failure(error)
            } catch {
                return .failure(.screenLockFailed(error.localizedDescription))
            }
        }
    }

    private func executeDisplaySleepFallback(primaryError: Error?) -> Result<Bool, PresenceError> {
        guard displaySleepExecutor.isAvailable() else {
            let reason = primaryError?.localizedDescription ?? "No supported macOS screen lock executor is available."
            return .failure(.screenLockFailed(reason))
        }
        do {
            try displaySleepExecutor.executeLock()
            return .success(false)
        } catch let fallbackError as PresenceError {
            return .failure(fallbackError)
        } catch {
            return .failure(.screenLockFailed(error.localizedDescription))
        }
    }

    private func verifyLockState() async -> Bool {
        if sessionLockQuery.isScreenCurrentlyLocked {
            return true
        }
        guard verificationTimeoutSeconds > 0 else {
            return sessionLockQuery.isScreenCurrentlyLocked
        }

        let deadline = clock.monotonicSeconds + verificationTimeoutSeconds
        let pollNanos = UInt64(verificationPollIntervalSeconds * 1_000_000_000)

        while clock.monotonicSeconds < deadline {
            try? await Task.sleep(nanoseconds: pollNanos)
            if sessionLockQuery.isScreenCurrentlyLocked {
                return true
            }
        }
        return sessionLockQuery.isScreenCurrentlyLocked
    }
}
