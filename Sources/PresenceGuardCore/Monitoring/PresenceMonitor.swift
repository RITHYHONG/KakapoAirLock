import Foundation

/// Combines camera capture, throttled Vision face detection, and read-only HID idle querying.
public final class PresenceMonitor: @unchecked Sendable {
    public let cameraManager: any CameraManaging
    public let faceDetectionService: any FaceDetectionServicing
    public let activityMonitor: any ActivityMonitoring

    public init(
        cameraManager: any CameraManaging = CameraManager(),
        faceDetectionService: any FaceDetectionServicing = FaceDetectionService(),
        activityMonitor: any ActivityMonitoring = ActivityMonitor()
    ) {
        self.cameraManager = cameraManager
        self.faceDetectionService = faceDetectionService
        self.activityMonitor = activityMonitor
        self.cameraManager.setFrameConsumer(faceDetectionService)
    }

    public func configure(
        with configuration: PresenceConfiguration,
        onDetection: @escaping @Sendable (DetectionResult, TimeInterval?) -> Void,
        onCameraEvent: @escaping @Sendable (CameraEvent) -> Void
    ) {
        faceDetectionService.updateConfiguration(
            detectionInterval: configuration.detectionIntervalSeconds,
            policy: DetectionPolicy(configuration: configuration)
        )
        faceDetectionService.setResultHandler { [activityMonitor] result in
            let idleSeconds = activityMonitor.secondsSinceLastUserInput()
            onDetection(result, idleSeconds)
        }
        cameraManager.setEventHandler(onCameraEvent)
    }

    public func updateDetectionConfiguration(_ configuration: PresenceConfiguration) {
        faceDetectionService.updateConfiguration(
            detectionInterval: configuration.detectionIntervalSeconds,
            policy: DetectionPolicy(configuration: configuration)
        )
    }

    public func start(preferredCameraID: String?) async throws {
        faceDetectionService.resetThrottle()
        try await cameraManager.start(preferredCameraID: preferredCameraID)
    }

    public func stop() async {
        await cameraManager.stop()
        faceDetectionService.resetThrottle()
    }

    public func availableCameras() -> [CameraDeviceInfo] {
        cameraManager.availableCameras()
    }

    public func currentHIDIdleSeconds() -> TimeInterval? {
        activityMonitor.secondsSinceLastUserInput()
    }

    public var detectionMetrics: DetectionMetrics {
        faceDetectionService.metrics
    }

    public var cameraState: CameraSessionState {
        cameraManager.currentState
    }
}
