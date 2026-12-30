import Foundation
import Testing
@testable import PresenceGuardCore

@Suite("Camera Hardware Integration Probe")
struct CameraIntegrationTests {
    @Test("AVFoundation camera discovery executes safely without crashing")
    func cameraDiscoveryExecutesSafely() {
        let manager = CameraManager()
        let devices = manager.availableCameras()
        // On MacBook Air M2 this normally discovers the FaceTime HD camera; headless CI may return 0.
        for device in devices {
            #expect(!device.id.isEmpty)
            #expect(!device.name.isEmpty)
        }
    }

    @Test("Camera permission query returns a valid macOS authorization status")
    func cameraPermissionStatusCheck() {
        let permissionManager = CameraPermissionManager()
        let status = permissionManager.authorizationStatus()
        #expect([.notDetermined, .authorized, .denied, .restricted].contains(status))
    }
}
