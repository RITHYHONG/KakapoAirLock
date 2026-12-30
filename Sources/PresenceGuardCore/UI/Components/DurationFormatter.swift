import Foundation

/// Formatted helpers for presenting countdowns and durations consistently across Menu Bar and Settings.
public enum DurationFormatter {
    public static func countdownString(seconds: TimeInterval) -> String {
        let clamped = max(0, Int(ceil(seconds)))
        let minutes = clamped / 60
        let secs = clamped % 60
        if minutes > 0 {
            return String(format: "%d:%02d", minutes, secs)
        }
        return "\(secs)s"
    }
}
