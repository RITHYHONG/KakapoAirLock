import CoreVideo
import Foundation
import os
import Testing
@testable import PresenceGuardCore

private final class StubVisionProcessor: VisionProcessing, @unchecked Sendable {
    private let resultProvider: @Sendable (TimeInterval, DetectionPolicy) -> DetectionResult
    private let countLock = OSAllocatedUnfairLock(initialState: 0)

    var invocationCount: Int {
        countLock.withLock { $0 }
    }

    init(resultProvider: @escaping @Sendable (TimeInterval, DetectionPolicy) -> DetectionResult) {
        self.resultProvider = resultProvider
    }

    func analyze(
        pixelBuffer: CVPixelBuffer,
        monotonicTimestamp: TimeInterval,
        policy: DetectionPolicy
    ) -> DetectionResult {
        countLock.withLock { $0 += 1 }
        return resultProvider(monotonicTimestamp, policy)
    }
}

enum SyntheticBufferFactory {
    static func makeYUV420Buffer(width: Int = 640, height: Int = 480, yValue: UInt8) throws -> CVPixelBuffer {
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
            throw NSError(domain: "SyntheticBufferFactory", code: Int(status))
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        if let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let planeHeight = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            memset(yBase, Int32(yValue), planeHeight * bytesPerRow)
        }
        if let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
            let planeHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            memset(uvBase, 128, planeHeight * bytesPerRow)
        }
        return buffer
    }

    static func makeBGRABuffer(width: Int = 320, height: Int = 240, r: UInt8, g: UInt8, b: UInt8) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw NSError(domain: "SyntheticBufferFactory", code: Int(status))
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                let row = y * bytesPerRow
                for x in 0..<width {
                    let offset = row + x * 4
                    ptr[offset] = b
                    ptr[offset + 1] = g
                    ptr[offset + 2] = r
                    ptr[offset + 3] = 255
                }
            }
        }
        return buffer
    }
}

private struct SendableBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

@Suite("Face Detection & Throttling Unit Tests")
struct FaceDetectionTests {
    @Test("FaceDetectionService throttles frames according to detectionInterval off main thread")
    func throttlingDropsIntermediateFrames() async throws {
        let stub = StubVisionProcessor { ts, _ in
            DetectionResult(monotonicTimestamp: ts, faceDetected: true, faceCount: 1, maxConfidence: 0.9, processingLatencyMs: 6.0)
        }
        let service = FaceDetectionService(processor: stub, detectionInterval: 2.0)

        let delivered = OSAllocatedUnfairLock(initialState: [DetectionResult]())
        service.setResultHandler { result in
            delivered.withLock { $0.append(result) }
        }

        let box = SendableBufferBox(buffer: try SyntheticBufferFactory.makeYUV420Buffer(yValue: 180))

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                // Simulate 10 fps frames arriving over 4.1 seconds -> should evaluate at t=0.0, 2.0, 4.0 (3 evaluations).
                for i in 0...41 {
                    service.consumeFrame(box.buffer, monotonicTimestamp: Double(i) * 0.1)
                }
                continuation.resume()
            }
        }

        let results = delivered.withLock { $0 }
        #expect(stub.invocationCount == 3)
        #expect(results.count == 3)
        #expect(service.metrics.framesReceived == 42)
        #expect(service.metrics.framesEvaluated == 3)
        #expect(service.metrics.framesDroppedByThrottle == 39)
        #expect(service.metrics.averageLatencyMs == 6.0)
    }

    @Test("Luminance estimator distinguishes dark and bright YUV and BGRA frames accurately")
    func luminanceEstimationAccuracy() throws {
        let darkYUV = try SyntheticBufferFactory.makeYUV420Buffer(yValue: 12)
        let brightYUV = try SyntheticBufferFactory.makeYUV420Buffer(yValue: 230)
        let darkBGRA = try SyntheticBufferFactory.makeBGRABuffer(r: 10, g: 10, b: 10)
        let brightBGRA = try SyntheticBufferFactory.makeBGRABuffer(r: 240, g: 240, b: 240)

        #expect(VisionProcessor.estimateLuminance(from: darkYUV) < 0.1)
        #expect(VisionProcessor.estimateLuminance(from: brightYUV) > 0.85)
        #expect(VisionProcessor.estimateLuminance(from: darkBGRA) < 0.1)
        #expect(VisionProcessor.estimateLuminance(from: brightBGRA) > 0.9)
    }

    @Test("resetThrottle permits immediate next evaluation")
    func resetThrottleAllowsImmediateFrame() async throws {
        let stub = StubVisionProcessor { ts, _ in
            DetectionResult(monotonicTimestamp: ts, faceDetected: false)
        }
        let service = FaceDetectionService(processor: stub, detectionInterval: 5.0)
        let box = SendableBufferBox(buffer: try SyntheticBufferFactory.makeYUV420Buffer(yValue: 120))

        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                service.consumeFrame(box.buffer, monotonicTimestamp: 10.0)
                service.consumeFrame(box.buffer, monotonicTimestamp: 11.0) // dropped
                service.resetThrottle()
                service.consumeFrame(box.buffer, monotonicTimestamp: 11.1) // evaluated
                continuation.resume()
            }
        }

        #expect(stub.invocationCount == 2)
    }

    @Test("consumeFrame safely ignores accidental main-thread calls")
    @MainActor
    func mainThreadGuardSkipsExecution() throws {
        let stub = StubVisionProcessor { ts, _ in
            DetectionResult(monotonicTimestamp: ts, faceDetected: true)
        }
        let service = FaceDetectionService(processor: stub, detectionInterval: 0.5)
        let buffer = try SyntheticBufferFactory.makeYUV420Buffer(yValue: 150)

        service.consumeFrame(buffer, monotonicTimestamp: 1.0)
        #expect(stub.invocationCount == 0)
    }
}
