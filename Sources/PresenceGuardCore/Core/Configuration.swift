import Foundation

/// Supported absence timeout presets exposed in Settings.
public enum AbsenceTimeoutOption: Int, CaseIterable, Codable, Sendable, Identifiable {
    case thirtySeconds = 30
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600
    case fifteenMinutes = 900

    public var id: Int { rawValue }

    public var seconds: TimeInterval {
        TimeInterval(rawValue)
    }

    public var displayName: String {
        switch self {
        case .thirtySeconds: return "30 seconds"
        case .oneMinute: return "1 minute"
        case .threeMinutes: return "3 minutes"
        case .fiveMinutes: return "5 minutes"
        case .tenMinutes: return "10 minutes"
        case .fifteenMinutes: return "15 minutes"
        }
    }
}

/// Supported frame evaluation intervals controlling CPU/battery tradeoff.
public enum DetectionIntervalOption: Double, CaseIterable, Codable, Sendable, Identifiable {
    case halfSecond = 0.5
    case oneSecond = 1.0
    case twoSeconds = 2.0
    case threeSeconds = 3.0
    case fiveSeconds = 5.0

    public var id: Double { rawValue }

    public var seconds: TimeInterval { rawValue }

    public var displayName: String {
        switch self {
        case .halfSecond: return "0.5 seconds (High responsiveness)"
        case .oneSecond: return "1 second (Balanced)"
        case .twoSeconds: return "2 seconds (Recommended)"
        case .threeSeconds: return "3 seconds (Low power)"
        case .fiveSeconds: return "5 seconds (Ultra low power)"
        }
    }
}

/// How keyboard and mouse HID activity supplements camera presence detection.
/// Activity is always bounded by `maxActivityOverrideSeconds` so input cannot indefinitely
/// suppress missing-camera detection.
public enum SupplementaryActivityMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Rely solely on camera face presence detection.
    case disabled
    /// Defer entering Possibly Away while recent HID input is observed, up to `maxActivityOverrideSeconds`.
    case graceExtension
    /// Pause an active countdown during recent HID input, up to `maxActivityOverrideSeconds` total.
    case pauseCountdown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .disabled: return "Camera only"
        case .graceExtension: return "Grace extension (Recommended)"
        case .pauseCountdown: return "Pause countdown briefly"
        }
    }

    public var descriptionText: String {
        switch self {
        case .disabled:
            return "Only face presence resets absence detection. Keyboard and mouse activity are ignored."
        case .graceExtension:
            return "Recent keyboard or mouse activity delays the absence countdown up to the configured maximum override window."
        case .pauseCountdown:
            return "Recent keyboard or mouse activity pauses an active countdown up to the configured maximum override window."
        }
    }
}

/// Native macOS screen-lock execution strategy.
public enum ScreenLockMethod: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Uses macOS Login framework immediate lock (`SACLockScreenImmediate`) with automatic `pmset` fallback.
    case immediate
    /// Strictly uses public `/usr/bin/pmset displaysleepnow` (requires macOS Lock Screen password set to Immediately).
    case displaySleepOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .immediate: return "Immediate Lock Screen (Recommended)"
        case .displaySleepOnly: return "Display Sleep (Public pmset only)"
        }
    }
}

/// Safe fallback behavior when the camera becomes unavailable or encounters an error.
public enum CameraErrorFallbackBehavior: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Fail safely: stop monitoring, warn the user, and never lock unexpectedly.
    case pauseAndNotify
    /// Opt-in fallback: monitor keyboard/mouse idle time (e.g., clamshell mode or video call) and warn the user.
    case hidInactivityFallback

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pauseAndNotify: return "Pause and notify (Safest)"
        case .hidInactivityFallback: return "Fall back to keyboard/mouse inactivity"
        }
    }
}

/// Persisted user configuration for PresenceGuard.
public struct PresenceConfiguration: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var isMonitoringEnabled: Bool
    public var absenceTimeout: AbsenceTimeoutOption
    public var detectionIntervalSeconds: TimeInterval
    public var selectedCameraID: String?
    public var supplementaryActivityMode: SupplementaryActivityMode
    public var maxActivityOverrideSeconds: TimeInterval
    public var recentActivityThresholdSeconds: TimeInterval
    public var absenceDebounceSeconds: TimeInterval
    public var presenceConfirmationFrames: Int
    public var minFaceConfidence: Float
    public var launchAtLogin: Bool
    public var startMonitoringAutomatically: Bool
    public var autoResumeAfterUnlock: Bool
    public var showDesktopNotifications: Bool
    public var enableSoundNotifications: Bool
    public var screenLockMethod: ScreenLockMethod
    public var cameraErrorFallback: CameraErrorFallbackBehavior
    public var startupGraceSeconds: TimeInterval

    public init(
        schemaVersion: Int = PresenceConfiguration.currentSchemaVersion,
        isMonitoringEnabled: Bool = true,
        absenceTimeout: AbsenceTimeoutOption = .threeMinutes,
        detectionIntervalSeconds: TimeInterval = DetectionIntervalOption.twoSeconds.seconds,
        selectedCameraID: String? = nil,
        supplementaryActivityMode: SupplementaryActivityMode = .graceExtension,
        maxActivityOverrideSeconds: TimeInterval = 60.0,
        recentActivityThresholdSeconds: TimeInterval = 5.0,
        absenceDebounceSeconds: TimeInterval = 3.0,
        presenceConfirmationFrames: Int = 1,
        minFaceConfidence: Float = 0.45,
        launchAtLogin: Bool = false,
        startMonitoringAutomatically: Bool = true,
        autoResumeAfterUnlock: Bool = true,
        showDesktopNotifications: Bool = true,
        enableSoundNotifications: Bool = false,
        screenLockMethod: ScreenLockMethod = .immediate,
        cameraErrorFallback: CameraErrorFallbackBehavior = .pauseAndNotify,
        startupGraceSeconds: TimeInterval = 5.0
    ) {
        self.schemaVersion = schemaVersion
        self.isMonitoringEnabled = isMonitoringEnabled
        self.absenceTimeout = absenceTimeout
        self.detectionIntervalSeconds = detectionIntervalSeconds
        self.selectedCameraID = selectedCameraID
        self.supplementaryActivityMode = supplementaryActivityMode
        self.maxActivityOverrideSeconds = maxActivityOverrideSeconds
        self.recentActivityThresholdSeconds = recentActivityThresholdSeconds
        self.absenceDebounceSeconds = absenceDebounceSeconds
        self.presenceConfirmationFrames = presenceConfirmationFrames
        self.minFaceConfidence = minFaceConfidence
        self.launchAtLogin = launchAtLogin
        self.startMonitoringAutomatically = startMonitoringAutomatically
        self.autoResumeAfterUnlock = autoResumeAfterUnlock
        self.showDesktopNotifications = showDesktopNotifications
        self.enableSoundNotifications = enableSoundNotifications
        self.screenLockMethod = screenLockMethod
        self.cameraErrorFallback = cameraErrorFallback
        self.startupGraceSeconds = startupGraceSeconds
    }

    public static let `default` = PresenceConfiguration()

    /// Imminent lock warning window (seconds before countdown expires).
    public var imminentLockThresholdSeconds: TimeInterval {
        min(10.0, max(5.0, absenceTimeout.seconds * 0.25))
    }

    /// Clamps numeric fields to safe operating bounds after loading from storage.
    public func validated() -> PresenceConfiguration {
        var copy = self
        copy.schemaVersion = Self.currentSchemaVersion
        copy.detectionIntervalSeconds = min(max(detectionIntervalSeconds, 0.5), 10.0)
        copy.maxActivityOverrideSeconds = min(max(maxActivityOverrideSeconds, 15.0), 300.0)
        copy.recentActivityThresholdSeconds = min(max(recentActivityThresholdSeconds, 1.0), 30.0)
        copy.absenceDebounceSeconds = min(max(absenceDebounceSeconds, 1.0), 15.0)
        copy.presenceConfirmationFrames = min(max(presenceConfirmationFrames, 1), 5)
        copy.minFaceConfidence = min(max(minFaceConfidence, 0.1), 0.95)
        copy.startupGraceSeconds = min(max(startupGraceSeconds, 2.0), 30.0)
        if let id = copy.selectedCameraID, id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.selectedCameraID = nil
        }
        return copy
    }
}
