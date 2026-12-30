import Foundation
import Testing
@testable import PresenceGuardCore

private final class StubCameraPermissionManager: CameraPermissionManaging, @unchecked Sendable {
    let statusToReturn: CameraAuthorizationStatus
    private(set) var requestCount = 0

    init(status: CameraAuthorizationStatus) {
        self.statusToReturn = status
    }

    func authorizationStatus() -> CameraAuthorizationStatus {
        statusToReturn
    }

    func requestAccess() async -> CameraAuthorizationStatus {
        requestCount += 1
        return statusToReturn
    }

    @MainActor
    func openSystemPrivacySettings() {}
}

@Suite("Camera Configuration & Permission Tests")
struct CameraModuleTests {
    @Test("Device resolver prefers built-in camera when no explicit selection is made")
    func prefersBuiltInCameraAutomatically() {
        let external = CameraDeviceInfo(
            id: "ext-1",
            name: "USB Webcam",
            isBuiltIn: false,
            isExternal: true
        )
        let builtIn = CameraDeviceInfo(
            id: "builtin-1",
            name: "FaceTime HD Camera",
            isBuiltIn: true
        )
        let resolved = CameraCaptureProfile.resolvePreferredDevice(
            from: [external, builtIn],
            preferredID: nil
        )
        #expect(resolved?.id == "builtin-1")
    }

    @Test("Device resolver respects explicit camera ID and detects missing selected device")
    func respectsExplicitCameraSelection() {
        let builtIn = CameraDeviceInfo(id: "builtin-1", name: "FaceTime HD", isBuiltIn: true)
        let external = CameraDeviceInfo(id: "ext-1", name: "Studio Display", isBuiltIn: false, isExternal: true)

        let selected = CameraCaptureProfile.resolvePreferredDevice(
            from: [builtIn, external],
            preferredID: "ext-1"
        )
        #expect(selected?.id == "ext-1")

        let disconnected = CameraCaptureProfile.resolvePreferredDevice(
            from: [builtIn],
            preferredID: "ext-1"
        )
        #expect(disconnected == nil)
    }

    @Test("Device resolver ignores disconnected devices")
    func ignoresDisconnectedDevices() {
        let disconnectedBuiltIn = CameraDeviceInfo(
            id: "builtin-1",
            name: "FaceTime HD",
            isBuiltIn: true,
            isConnected: false
        )
        let connectedExternal = CameraDeviceInfo(
            id: "ext-1",
            name: "External Cam",
            isBuiltIn: false,
            isExternal: true,
            isConnected: true
        )
        let resolved = CameraCaptureProfile.resolvePreferredDevice(
            from: [disconnectedBuiltIn, connectedExternal],
            preferredID: nil
        )
        #expect(resolved?.id == "ext-1")
    }

    @Test("CameraManager handles denied permission cleanly without crashing")
    func deniedPermissionThrowsAndSetsFailedState() async {
        let permissionStub = StubCameraPermissionManager(status: .denied)
        let manager = CameraManager(permissionManager: permissionStub)

        await #expect(throws: PresenceError.cameraPermissionDenied) {
            try await manager.start(preferredCameraID: nil)
        }
        #expect(manager.currentState == .failed(.cameraPermissionDenied))
    }

    @Test("CameraManager handles restricted permission cleanly")
    func restrictedPermissionThrowsAndSetsFailedState() async {
        let permissionStub = StubCameraPermissionManager(status: .restricted)
        let manager = CameraManager(permissionManager: permissionStub)

        await #expect(throws: PresenceError.cameraPermissionRestricted) {
            try await manager.start(preferredCameraID: nil)
        }
        #expect(manager.currentState == .failed(.cameraPermissionRestricted))
    }

    @Test("CameraManager stop transitions cleanly to stopped state")
    func stopResetsState() async {
        let permissionStub = StubCameraPermissionManager(status: .denied)
        let manager = CameraManager(permissionManager: permissionStub)
        await manager.stop()
        #expect(manager.currentState == .stopped)
    }
}
