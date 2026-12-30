import CoreGraphics
import Foundation
import IOKit

/// Read-only provider of elapsed time since the last macOS HID (keyboard/mouse/trackpad) event.
/// Requires NO Accessibility or Input Monitoring permissions and NEVER inspects input content.
public protocol ActivityMonitoring: Sendable {
    func secondsSinceLastUserInput() -> TimeInterval?
}

/// Native macOS HID idle-time reader backed by IOKit `IOHIDSystem` (`HIDIdleTime`),
/// with a `CGEventSource` fallback.
public final class ActivityMonitor: ActivityMonitoring, Sendable {
    public init() {}

    public func secondsSinceLastUserInput() -> TimeInterval? {
        if let ioKitIdle = readIOKitHIDIdleSeconds() {
            return ioKitIdle
        }
        return readCoreGraphicsIdleSeconds()
    }

    private func readIOKitHIDIdleSeconds() -> TimeInterval? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOHIDSystem")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "HIDIdleTime" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        if let number = property as? NSNumber {
            let nanoseconds = number.uint64Value
            return TimeInterval(nanoseconds) / 1_000_000_000.0
        }

        if let data = property as? Data, data.count >= MemoryLayout<UInt64>.size {
            let nanoseconds = data.withUnsafeBytes { $0.load(as: UInt64.self) }
            return TimeInterval(nanoseconds) / 1_000_000_000.0
        }

        return nil
    }

    private func readCoreGraphicsIdleSeconds() -> TimeInterval? {
        let eventTypes: [CGEventType] = [
            .keyDown,
            .mouseMoved,
            .leftMouseDown,
            .rightMouseDown,
            .scrollWheel,
            .flagsChanged
        ]
        var minIdle: TimeInterval?
        for type in eventTypes {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
            if seconds.isFinite && seconds >= 0 {
                minIdle = min(minIdle ?? seconds, seconds)
            }
        }
        return minIdle
    }
}
