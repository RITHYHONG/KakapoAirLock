import AppKit
import AVFoundation
import Foundation

/// Standard macOS camera authorization states.
public enum CameraAuthorizationStatus: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    public var isGranted: Bool {
        self == .authorized
    }

    public var displayName: String {
        switch self {
        case .notDetermined: return "Not Requested"
        case .authorized: return "Authorized"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        }
    }

    public init(avStatus: AVAuthorizationStatus) {
        switch avStatus {
        case .notDetermined: self = .notDetermined
        case .authorized: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        @unknown default: self = .denied
        }
    }
}

public protocol CameraPermissionManaging: Sendable {
    func authorizationStatus() -> CameraAuthorizationStatus
    func requestAccess() async -> CameraAuthorizationStatus
    @MainActor func openSystemPrivacySettings()
}

/// Manages macOS camera authorization strictly through Apple's standard AVFoundation privacy APIs.
public final class CameraPermissionManager: CameraPermissionManaging, Sendable {
    public init() {}

    public func authorizationStatus() -> CameraAuthorizationStatus {
        CameraAuthorizationStatus(avStatus: AVCaptureDevice.authorizationStatus(for: .video))
    }

    public func requestAccess() async -> CameraAuthorizationStatus {
        let current = authorizationStatus()
        switch current {
        case .authorized, .denied, .restricted:
            return current
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? .authorized : authorizationStatus()
        }
    }

    @MainActor
    public func openSystemPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }
}
