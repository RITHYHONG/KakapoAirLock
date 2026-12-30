import Foundation

/// Recoverable and non-recoverable runtime errors handled safely by PresenceGuard.
public enum PresenceError: Error, Equatable, Sendable, LocalizedError {
    case cameraPermissionDenied
    case cameraPermissionRestricted
    case cameraUnavailable
    case cameraOccupiedByAnotherApp
    case cameraDisconnected
    case cameraInitializationTimeout
    case cameraConfigurationFailed(String)
    case visionDetectionFailed(String)
    case screenLockFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cameraPermissionDenied:
            return "Camera access was denied. Grant permission in System Settings → Privacy & Security → Camera."
        case .cameraPermissionRestricted:
            return "Camera access is restricted by system policy or Screen Time."
        case .cameraUnavailable:
            return "No compatible camera is currently available."
        case .cameraOccupiedByAnotherApp:
            return "The camera is temporarily in use by another application or system mode."
        case .cameraDisconnected:
            return "The selected camera was disconnected."
        case .cameraInitializationTimeout:
            return "Timed out waiting for the camera to initialize."
        case .cameraConfigurationFailed(let detail):
            return "Camera configuration failed: \(detail)"
        case .visionDetectionFailed(let detail):
            return "Face detection encountered an error: \(detail)"
        case .screenLockFailed(let detail):
            return "Automatic screen lock failed: \(detail)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .cameraPermissionDenied: return "Camera Permission Denied"
        case .cameraPermissionRestricted: return "Camera Restricted"
        case .cameraUnavailable: return "Camera Unavailable"
        case .cameraOccupiedByAnotherApp: return "Camera In Use"
        case .cameraDisconnected: return "Camera Disconnected"
        case .cameraInitializationTimeout: return "Camera Timeout"
        case .cameraConfigurationFailed: return "Camera Setup Error"
        case .visionDetectionFailed: return "Detection Error"
        case .screenLockFailed: return "Screen Lock Error"
        }
    }

    /// Indicates whether automatic recovery should be attempted if hardware or session state improves.
    public var isAutoRecoverable: Bool {
        switch self {
        case .cameraOccupiedByAnotherApp, .cameraDisconnected, .cameraUnavailable, .cameraInitializationTimeout:
            return true
        case .cameraPermissionDenied, .cameraPermissionRestricted, .cameraConfigurationFailed, .visionDetectionFailed, .screenLockFailed:
            return false
        }
    }
}
