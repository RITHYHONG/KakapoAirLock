import AppKit
import CoreGraphics
import Foundation
import os

/// System-level session, display, and power lifecycle events emitted by `SessionStateMonitor`.
public enum SessionLifecycleEvent: Equatable, Sendable {
    case screenLocked
    case screenUnlocked
    case systemWillSleep
    case systemDidWake(isScreenLocked: Bool)
    case displaysDidSleep
    case displaysDidWake(isScreenLocked: Bool)
    case sessionResignedActive
    case sessionBecameActive(isScreenLocked: Bool)
    case screenParametersChanged(displayCount: Int)
}

/// Observes macOS screen lock/unlock, sleep/wake, display sleep, fast user switching,
/// and multi-display topology changes via supported native system notifications and `CGSession`.
public final class SessionStateMonitor: SessionLockQuerying, @unchecked Sendable {
    private struct State {
        var cachedLockedState: Bool
        var isStarted: Bool = false
        var handler: (@Sendable (SessionLifecycleEvent) -> Void)?
    }

    private let stateLock: OSAllocatedUnfairLock<State>
    private var distributedTokens: [NSObjectProtocol] = []
    private var workspaceTokens: [NSObjectProtocol] = []
    private var defaultCenterTokens: [NSObjectProtocol] = []

    public init() {
        let initialLocked = Self.queryCGSessionLockedState() ?? false
        self.stateLock = OSAllocatedUnfairLock(initialState: State(cachedLockedState: initialLocked))
    }

    deinit {
        stop()
    }

    /// Ground-truth lock status queried from `CGSessionCopyCurrentDictionary()`,
    /// falling back to the last observed distributed notification state.
    public var isScreenCurrentlyLocked: Bool {
        if let live = Self.queryCGSessionLockedState() {
            stateLock.withLock { $0.cachedLockedState = live }
            return live
        }
        return stateLock.withLock { $0.cachedLockedState }
    }

    public func setEventHandler(_ handler: (@Sendable (SessionLifecycleEvent) -> Void)?) {
        stateLock.withLock { $0.handler = handler }
    }

    public func start() {
        let shouldInstall = stateLock.withLock { state -> Bool in
            guard !state.isStarted else { return false }
            state.isStarted = true
            return true
        }
        guard shouldInstall else { return }

        let dnc = DistributedNotificationCenter.default()
        let lockedToken = dnc.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateCachedLockAndEmit(locked: true, event: .screenLocked)
        }

        let unlockedToken = dnc.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.updateCachedLockAndEmit(locked: false, event: .screenUnlocked)
        }
        distributedTokens = [lockedToken, unlockedToken]

        let wsnc = NSWorkspace.shared.notificationCenter
        let willSleep = wsnc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emit(.systemWillSleep)
        }

        let didWake = wsnc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.emit(.systemDidWake(isScreenLocked: self.isScreenCurrentlyLocked))
        }

        let screensSlept = wsnc.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emit(.displaysDidSleep)
        }

        let screensWoke = wsnc.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.emit(.displaysDidWake(isScreenLocked: self.isScreenCurrentlyLocked))
        }

        let resigned = wsnc.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.emit(.sessionResignedActive)
        }

        let becameActive = wsnc.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.emit(.sessionBecameActive(isScreenLocked: self.isScreenCurrentlyLocked))
        }

        workspaceTokens = [willSleep, didWake, screensSlept, screensWoke, resigned, becameActive]

        let screensChanged = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let count = NSScreen.screens.count
            self?.emit(.screenParametersChanged(displayCount: count))
        }
        defaultCenterTokens = [screensChanged]
    }

    public func stop() {
        let wasStarted = stateLock.withLock { state -> Bool in
            let active = state.isStarted
            state.isStarted = false
            return active
        }
        guard wasStarted else { return }

        let dnc = DistributedNotificationCenter.default()
        for token in distributedTokens {
            dnc.removeObserver(token)
        }
        distributedTokens.removeAll()

        let wsnc = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens {
            wsnc.removeObserver(token)
        }
        workspaceTokens.removeAll()

        for token in defaultCenterTokens {
            NotificationCenter.default.removeObserver(token)
        }
        defaultCenterTokens.removeAll()
    }

    private func updateCachedLockAndEmit(locked: Bool, event: SessionLifecycleEvent) {
        let handler = stateLock.withLock { state -> (@Sendable (SessionLifecycleEvent) -> Void)? in
            state.cachedLockedState = locked
            return state.handler
        }
        handler?(event)
    }

    private func emit(_ event: SessionLifecycleEvent) {
        let handler = stateLock.withLock { $0.handler }
        handler?(event)
    }

    /// Queries CoreGraphics window server session metadata for `CGSSessionScreenIsLocked`.
    public static func queryCGSessionLockedState() -> Bool? {
        guard let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return nil
        }
        if let lockedBool = sessionDict["CGSSessionScreenIsLocked"] as? Bool {
            return lockedBool
        }
        if let lockedNumber = sessionDict["CGSSessionScreenIsLocked"] as? NSNumber {
            return lockedNumber.boolValue
        }
        return false
    }
}
