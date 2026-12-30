import AVFoundation
import CoreVideo
import Foundation

/// Lightweight, Sendable descriptor of an available macOS video capture device.
public struct CameraDeviceInfo: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let manufacturer: String
    public let isBuiltIn: Bool
    public let isExternal: Bool
    public let isContinuityCamera: Bool
    public let isConnected: Bool

    public init(
        id: String,
        name: String,
        manufacturer: String = "",
        isBuiltIn: Bool,
        isExternal: Bool = false,
        isContinuityCamera: Bool = false,
        isConnected: Bool = true
    ) {
        self.id = id
        self.name = name
        self.manufacturer = manufacturer
        self.isBuiltIn = isBuiltIn
        self.isExternal = isExternal
        self.isContinuityCamera = isContinuityCamera
        self.isConnected = isConnected
    }

    public init(device: AVCaptureDevice) {
        self.id = device.uniqueID
        self.name = device.localizedName
        self.manufacturer = device.manufacturer
        self.isBuiltIn = device.deviceType == .builtInWideAngleCamera
        self.isExternal = device.deviceType == .external
        self.isContinuityCamera = device.deviceType == .continuityCamera
        self.isConnected = device.isConnected
    }
}

/// Low-overhead capture settings optimized for Apple Silicon face presence detection.
public struct CameraCaptureProfile: Equatable, Sendable {
    public enum PresetPreference: String, Sendable, Equatable {
        case vga640x480
        case medium
        case low

        public var avPreset: AVCaptureSession.Preset {
            switch self {
            case .vga640x480: return .vga640x480
            case .medium: return .medium
            case .low: return .low
            }
        }
    }

    /// Preferred capture preset. VGA 640x480 YUV420 provides high Vision accuracy with tiny buffers (~450 KB).
    public var presetPreference: PresetPreference
    /// Target hardware capture FPS ceiling (falls back cleanly to device's supported min FPS).
    public var targetFramesPerSecond: Double
    /// Native YUV bi-planar format avoids CPU RGB conversion because Apple Vision consumes YUV directly.
    public var pixelFormat: OSType
    /// Maximum seconds allowed for AVFoundation session startup before failing safely.
    public var initializationTimeoutSeconds: TimeInterval

    public init(
        presetPreference: PresetPreference = .vga640x480,
        targetFramesPerSecond: Double = 10.0,
        pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        initializationTimeoutSeconds: TimeInterval = 10.0
    ) {
        self.presetPreference = presetPreference
        self.targetFramesPerSecond = max(1.0, targetFramesPerSecond)
        self.pixelFormat = pixelFormat
        self.initializationTimeoutSeconds = max(2.0, initializationTimeoutSeconds)
    }

    public static let efficientDefault = CameraCaptureProfile()

    /// Resolves the best device given an optional user-preferred camera ID.
    public static func resolvePreferredDevice(
        from devices: [CameraDeviceInfo],
        preferredID: String?
    ) -> CameraDeviceInfo? {
        let connected = devices.filter(\.isConnected)
        if let preferredID {
            if let exact = connected.first(where: { $0.id == preferredID }) {
                return exact
            }
            return nil
        }
        if let builtIn = connected.first(where: \.isBuiltIn) {
            return builtIn
        }
        if let external = connected.first(where: { $0.isExternal && !$0.isContinuityCamera }) {
            return external
        }
        return connected.first
    }
}
