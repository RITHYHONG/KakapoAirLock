import CoreVideo
import Foundation
import Testing
@testable import PresenceGuardCore

private func makeBlankYUV420(width: Int = 640, height: Int = 480, yValue: UInt8) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        nil,
        &pixelBuffer
    )
    guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
        throw NSError(domain: "VisionPipelineIntegrationTests", code: Int(status))
    }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    if let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
        memset(yBase, Int32(yValue), CVPixelBufferGetHeightOfPlane(buffer, 0) * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
    }
    if let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
        memset(uvBase, 128, CVPixelBufferGetHeightOfPlane(buffer, 1) * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
    }
    return buffer
}

@Suite("Apple Vision Pipeline Integration Tests")
struct VisionPipelineIntegrationTests {
    @Test("VisionProcessor executes real VNDetectFaceRectanglesRequest off main thread on dark and bright frames")
    func realVisionPipelineBlankFrames() async throws {
        let processor = VisionProcessor()
        let service = FaceDetectionService(processor: processor, detectionInterval: 0.5)

        let darkFrame = try makeBlankYUV420(yValue: 10)
        let darkResult = await service.evaluateOffMainThread(pixelBuffer: darkFrame, monotonicTimestamp: 1.0)
        #expect(darkResult.error == nil)
        #expect(darkResult.faceDetected == false)
        #expect(darkResult.faceCount == 0)
        #expect(darkResult.isLowLight == true)
        #expect(darkResult.processingLatencyMs >= 0)

        let brightFrame = try makeBlankYUV420(yValue: 210)
        let brightResult = await service.evaluateOffMainThread(pixelBuffer: brightFrame, monotonicTimestamp: 2.0)
        #expect(brightResult.error == nil)
        #expect(brightResult.faceDetected == false)
        #expect(brightResult.isLowLight == false)
    }

    @Test("Reused VNDetectFaceRectanglesRequest remains stable across consecutive evaluations")
    func repeatedEvaluationsStability() async throws {
        let processor = VisionProcessor()
        let service = FaceDetectionService(processor: processor, detectionInterval: 0.5)
        let frame = try makeBlankYUV420(yValue: 140)

        for i in 1...10 {
            let result = await service.evaluateOffMainThread(
                pixelBuffer: frame,
                monotonicTimestamp: Double(i)
            )
            #expect(result.error == nil)
            #expect(result.faceDetected == false)
        }
    }
}
