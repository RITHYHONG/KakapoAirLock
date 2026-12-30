import Foundation

/// Abstraction over wall-clock and monotonic time for deterministic state machine testing.
public protocol ClockProtocol: Sendable {
    var now: Date { get }
    var monotonicSeconds: TimeInterval { get }
}

/// Production system clock backed by `Date` and `ProcessInfo.systemUptime`.
public struct SystemClock: ClockProtocol, Sendable {
    public init() {}

    public var now: Date {
        Date()
    }

    public var monotonicSeconds: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}
