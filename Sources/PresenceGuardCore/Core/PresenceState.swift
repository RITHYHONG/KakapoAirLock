import Foundation

/// Visual status indicator category for the macOS menu bar icon.
public enum MenuBarIndicator: Equatable, Sendable {
    /// Person detected / active presence.
    case green
    /// Absence countdown in progress.
    case yellow
    /// Lock imminent or locking in progress.
    case red
    /// Monitoring disabled, paused, initializing, locked, or stopped on error.
    case gray
}

/// Complete presence detection state machine states.
public enum PresenceState: Equatable, Sendable {
    case initializing
    case present
    case possiblyAway(elapsed: TimeInterval, remaining: TimeInterval)
    case away
    case locking
    case locked
    case paused(until: Date?)
    case error(PresenceError)

    public var displayTitle: String {
        switch self {
        case .initializing:
            return "Initializing…"
        case .present:
            return "Person Present"
        case .possiblyAway:
            return "Possibly Away"
        case .away:
            return "Away"
        case .locking:
            return "Locking Mac…"
        case .locked:
            return "Screen Locked"
        case .paused(let until):
            if let until {
                let formatter = DateFormatter()
                formatter.timeStyle = .short
                return "Paused until \(formatter.string(from: until))"
            }
            return "Monitoring Paused"
        case .error(let error):
            return error.shortTitle
        }
    }

    public var isCameraRequired: Bool {
        switch self {
        case .initializing, .present, .possiblyAway, .away:
            return true
        case .locking, .locked, .paused, .error:
            return false
        }
    }

    public var remainingCountdownSeconds: TimeInterval? {
        if case .possiblyAway(_, let remaining) = self {
            return max(0, remaining)
        }
        return nil
    }

    public func menuBarIndicator(imminentThreshold: TimeInterval) -> MenuBarIndicator {
        switch self {
        case .present:
            return .green
        case .possiblyAway(_, let remaining):
            return remaining <= imminentThreshold ? .red : .yellow
        case .away, .locking:
            return .red
        case .initializing, .locked, .paused, .error:
            return .gray
        }
    }
}
