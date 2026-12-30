import CoreML
import CoreVideo
import Foundation
import os
import Vision

public protocol VisionProcessing: Sendable {
    func analyze(
        pixelBuffer: CVPixelBuffer,
        monotonicTimestamp: TimeInterval,
        policy: DetectionPolicy
    ) -> DetectionResult
}

/// Apple Vision face presence detector optimized for low CPU/RAM overhead on Apple Silicon.
///
/// Key optimizations:
/// - Reuses a single `VNDetectFaceRectanglesRequest` instance protected by a lock.
/// - Consumes `CVPixelBuffer` directly (zero image copy, zero RGB conversion).
/// - Executes inside `autoreleasepool` so transient Vision/Metal allocations release immediately.
/// - Estimates ambient lighting via 64-point strided Y-plane sampling with zero allocations.
/// - Automatically falls back to a CPU compute device if GPU/ANE surfaces are temporarily unavailable.
/// - Performs face presence detection ONLY (never extracts faceprints or biometric identities).
public final class VisionProcessor: VisionProcessing, @unchecked Sendable {
    private let clock: any ClockProtocol
    private let requestLock = OSAllocatedUnfairLock()
    private let faceRequest: VNDetectFaceRectanglesRequest
    private let cpuFallbackRequest: VNDetectFaceRectanglesRequest

    public init(clock: any ClockProtocol = SystemClock()) {
        self.clock = clock
        self.faceRequest = Self.makeRequest(preferCPUOnly: false)
        self.cpuFallbackRequest = Self.makeRequest(preferCPUOnly: true)
    }

    private static func makeRequest(preferCPUOnly: Bool) -> VNDetectFaceRectanglesRequest {
        let request = VNDetectFaceRectanglesRequest()
        if VNDetectFaceRectanglesRequest.supportedRevisions.contains(VNDetectFaceRectanglesRequestRevision3) {
            request.revision = VNDetectFaceRectanglesRequestRevision3
        }
        if preferCPUOnly,
           let cpuDevice = MLComputeDevice.allComputeDevices.first(where: {
               if case .cpu = $0 { return true }
               return false
           })
        {
            request.setComputeDevice(cpuDevice, for: .main)
        }
        return request
    }

    public func analyze(
        pixelBuffer: CVPixelBuffer,
        monotonicTimestamp: TimeInterval,
        policy: DetectionPolicy
    ) -> DetectionResult {
        let start = clock.monotonicSeconds
        let now = clock.now
        let luminance = Self.estimateLuminance(from: pixelBuffer)
        let isLowLight = luminance < policy.lowLightLuminanceThreshold
        let requiredConfidence = isLowLight
            ? min(policy.minConfidence, policy.lowLightMinConfidence)
            : policy.minConfidence

        requestLock.lock()
        defer { requestLock.unlock() }

        return autoreleasepool {
            do {
                let observations = try performDetection(on: pixelBuffer)
                let validFaces = observations.filter { observation in
                    let box = observation.boundingBox
                    return observation.confidence >= requiredConfidence
                        && Double(box.width) >= policy.minFaceNormalizedWidth
                        && Double(box.height) >= policy.minFaceNormalizedHeight
                }

                let maxConfidence = validFaces.map(\.confidence).max() ?? 0
                let largestArea = validFaces
                    .map { Double($0.boundingBox.width * $0.boundingBox.height) }
                    .max() ?? 0
                let latencyMs = max(0, (clock.monotonicSeconds - start) * 1000.0)

                return DetectionResult(
                    timestamp: now,
                    monotonicTimestamp: monotonicTimestamp,
                    faceDetected: !validFaces.isEmpty,
                    faceCount: validFaces.count,
                    maxConfidence: maxConfidence,
                    largestFaceRelativeArea: largestArea,
                    ambientLuminance: luminance,
                    isLowLight: isLowLight,
                    processingLatencyMs: latencyMs,
                    error: nil
                )
            } catch {
                let latencyMs = max(0, (clock.monotonicSeconds - start) * 1000.0)
                return DetectionResult(
                    timestamp: now,
                    monotonicTimestamp: monotonicTimestamp,
                    faceDetected: false,
                    faceCount: 0,
                    maxConfidence: 0,
                    largestFaceRelativeArea: 0,
                    ambientLuminance: luminance,
                    isLowLight: isLowLight,
                    processingLatencyMs: latencyMs,
                    error: .visionDetectionFailed(error.localizedDescription)
                )
            }
        }
    }

    private func performDetection(on pixelBuffer: CVPixelBuffer) throws -> [VNFaceObservation] {
        do {
            let handler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: .up,
                options: [:]
            )
            try handler.perform([faceRequest])
            return faceRequest.results ?? []
        } catch {
            // Fallback to explicit CPU compute device if GPU/ANE surface allocation fails.
            let fallbackHandler = VNImageRequestHandler(
                cvPixelBuffer: pixelBuffer,
                orientation: .up,
                options: [:]
            )
            try fallbackHandler.perform([cpuFallbackRequest])
            return cpuFallbackRequest.results ?? []
        }
    }

    /// Zero-allocation 8x8 strided luminance estimate normalized to `0.0...1.0`.
    public static func estimateLuminance(from pixelBuffer: CVPixelBuffer) -> Double {
        let lockResult = CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        guard lockResult == kCVReturnSuccess else { return 0.5 }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let gridSteps = 8

        if CVPixelBufferIsPlanar(pixelBuffer),
           let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)
        {
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0, bytesPerRow > 0 else { return 0.5 }

            let ptr = yBase.assumingMemoryBound(to: UInt8.self)
            var sum: Double = 0
            var count = 0

            for gy in 0..<gridSteps {
                let y = min(height - 1, (gy * height) / gridSteps + height / (gridSteps * 2))
                let rowOffset = y * bytesPerRow
                for gx in 0..<gridSteps {
                    let x = min(width - 1, (gx * width) / gridSteps + width / (gridSteps * 2))
                    sum += Double(ptr[rowOffset + x])
                    count += 1
                }
            }

            guard count > 0 else { return 0.5 }
            return min(max((sum / Double(count)) / 255.0, 0.0), 1.0)
        }

        // Fallback for non-planar 32-bit BGRA buffers.
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        guard pixelFormat == kCVPixelFormatType_32BGRA || pixelFormat == kCVPixelFormatType_32RGBA,
              let base = CVPixelBufferGetBaseAddress(pixelBuffer)
        else {
            return 0.5
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0, bytesPerRow >= width * 4 else { return 0.5 }

        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let isBGRA = pixelFormat == kCVPixelFormatType_32BGRA
        var sum: Double = 0
        var count = 0

        for gy in 0..<gridSteps {
            let y = min(height - 1, (gy * height) / gridSteps + height / (gridSteps * 2))
            let rowOffset = y * bytesPerRow
            for gx in 0..<gridSteps {
                let x = min(width - 1, (gx * width) / gridSteps + width / (gridSteps * 2))
                let offset = rowOffset + x * 4
                let r = Double(ptr[offset + (isBGRA ? 2 : 0)])
                let g = Double(ptr[offset + 1])
                let b = Double(ptr[offset + (isBGRA ? 0 : 2)])
                sum += 0.299 * r + 0.587 * g + 0.114 * b
                count += 1
            }
        }

        guard count > 0 else { return 0.5 }
        return min(max((sum / Double(count)) / 255.0, 0.0), 1.0)
    }
}
