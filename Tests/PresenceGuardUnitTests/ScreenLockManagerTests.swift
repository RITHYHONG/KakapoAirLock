import Foundation
import os
import Testing
@testable import PresenceGuardCore

private extension Result where Success == Void, Failure == PresenceError {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    var failureError: PresenceError? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

private final class StubLockExecutor: ScreenLockExecuting, @unchecked Sendable {
    let strategyName: String
    private let available: Bool
    private let lock = OSAllocatedUnfairLock(initialState: 0)
    private let onExecute: @Sendable () throws -> Void

    var callCount: Int { lock.withLock { $0 } }

    init(
        strategyName: String,
        available: Bool = true,
        onExecute: @escaping @Sendable () throws -> Void = {}
    ) {
        self.strategyName = strategyName
        self.available = available
        self.onExecute = onExecute
    }

    func isAvailable() -> Bool { available }

    func executeLock() throws {
        lock.withLock { $0 += 1 }
        try onExecute()
    }
}

private final class StubSessionLockQuery: SessionLockQuerying, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)

    var isScreenCurrentlyLocked: Bool {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}

private final class TestClock: ClockProtocol, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: 1000.0)
    var now: Date { Date(timeIntervalSince1970: 1_760_000_000 + monotonicSeconds) }
    var monotonicSeconds: TimeInterval { lock.withLock { $0 } }
    func advance(by seconds: TimeInterval) { lock.withLock { $0 += seconds } }
}

@Suite("ScreenLockManager Safeguard & Fallback Tests")
struct ScreenLockManagerTests {
    @Test("Already-locked session skips invoking any lock executor")
    func skipsLockWhenSessionAlreadyLocked() async {
        let sessionQuery = StubSessionLockQuery()
        sessionQuery.isScreenCurrentlyLocked = true

        let primary = StubLockExecutor(strategyName: "Primary")
        let fallback = StubLockExecutor(strategyName: "Fallback")
        let manager = ScreenLockManager(
            immediateExecutor: primary,
            displaySleepExecutor: fallback,
            sessionLockQuery: sessionQuery,
            clock: TestClock()
        )

        let result = await manager.lockScreen(method: .immediate)
        #expect(result.isSuccess)
        #expect(primary.callCount == 0)
        #expect(fallback.callCount == 0)
    }

    @Test("Immediate lock executes primary strategy and verifies session transition to locked")
    func immediateLockExecutesAndVerifies() async {
        let sessionQuery = StubSessionLockQuery()
        let primary = StubLockExecutor(strategyName: "Primary") {
            sessionQuery.isScreenCurrentlyLocked = true
        }
        let fallback = StubLockExecutor(strategyName: "Fallback")
        let manager = ScreenLockManager(
            immediateExecutor: primary,
            displaySleepExecutor: fallback,
            sessionLockQuery: sessionQuery,
            clock: TestClock(),
            verificationTimeoutSeconds: 0.5,
            verificationPollIntervalSeconds: 0.01
        )

        let result = await manager.lockScreen(method: .immediate)
        #expect(result.isSuccess)
        #expect(primary.callCount == 1)
        #expect(fallback.callCount == 0)
    }

    @Test("Cooldown guard prevents repeated lock triggers within cooldown window")
    func cooldownPreventsRepeatedLocks() async {
        let sessionQuery = StubSessionLockQuery()
        let clock = TestClock()
        let primary = StubLockExecutor(strategyName: "Primary") {
            sessionQuery.isScreenCurrentlyLocked = true
        }
        let manager = ScreenLockManager(
            immediateExecutor: primary,
            displaySleepExecutor: StubLockExecutor(strategyName: "Fallback"),
            sessionLockQuery: sessionQuery,
            clock: clock,
            cooldownSeconds: 10.0,
            verificationTimeoutSeconds: 0.2,
            verificationPollIntervalSeconds: 0.01
        )

        let first = await manager.lockScreen(method: .immediate)
        #expect(first.isSuccess)
        #expect(primary.callCount == 1)

        // Simulate rapid unlock + accidental re-trigger 3 seconds later -> blocked by cooldown!
        sessionQuery.isScreenCurrentlyLocked = false
        clock.advance(by: 3.0)
        let second = await manager.lockScreen(method: .immediate)
        #expect(!second.isSuccess)
        #expect(primary.callCount == 1)

        // After cooldown expires (11s total) -> permitted again
        clock.advance(by: 8.0)
        let third = await manager.lockScreen(method: .immediate)
        #expect(third.isSuccess)
        #expect(primary.callCount == 2)
    }

    @Test("Automatic fallback runs displaySleepExecutor when immediate executor fails")
    func fallbackRunsWhenPrimaryFails() async {
        let sessionQuery = StubSessionLockQuery()
        let primary = StubLockExecutor(strategyName: "Primary") {
            throw PresenceError.screenLockFailed("Primary unavailable")
        }
        let fallback = StubLockExecutor(strategyName: "Fallback")
        let manager = ScreenLockManager(
            immediateExecutor: primary,
            displaySleepExecutor: fallback,
            sessionLockQuery: sessionQuery,
            clock: TestClock()
        )

        let result = await manager.lockScreen(method: .immediate)
        #expect(result.isSuccess)
        #expect(primary.callCount == 1)
        #expect(fallback.callCount == 1)
    }

    @Test("DisplaySleepOnly mode strictly uses public pmset executor and skips primary")
    func displaySleepOnlySkipsPrimary() async {
        let sessionQuery = StubSessionLockQuery()
        let primary = StubLockExecutor(strategyName: "Primary")
        let fallback = StubLockExecutor(strategyName: "Fallback")
        let manager = ScreenLockManager(
            immediateExecutor: primary,
            displaySleepExecutor: fallback,
            sessionLockQuery: sessionQuery,
            clock: TestClock()
        )

        let result = await manager.lockScreen(method: .displaySleepOnly)
        #expect(result.isSuccess)
        #expect(primary.callCount == 0)
        #expect(fallback.callCount == 1)
    }

    @Test("Fails gracefully when both executors fail")
    func gracefulFailureWhenAllExecutorsFail() async {
        let sessionQuery = StubSessionLockQuery()
        let primary = StubLockExecutor(strategyName: "Primary", available: false)
        let fallback = StubLockExecutor(strategyName: "Fallback") {
            throw PresenceError.screenLockFailed("pmset permission denied")
        }
        let manager = ScreenLockManager(
            immediateExecutor: primary,
            displaySleepExecutor: fallback,
            sessionLockQuery: sessionQuery,
            clock: TestClock()
        )

        let result = await manager.lockScreen(method: .immediate)
        #expect(result.failureError == .screenLockFailed("pmset permission denied"))
    }

    @Test("LoginItemManager reports unbundled status safely outside .app bundle")
    func loginItemUnbundledGuard() throws {
        let manager = LoginItemManager(isBundledAppProvider: { false })
        #expect(manager.currentStatus() == .unavailableNotBundled)
        #expect(try manager.setEnabled(true) == .unavailableNotBundled)
    }
}
