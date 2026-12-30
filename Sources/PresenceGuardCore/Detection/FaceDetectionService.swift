import CoreVideo
import Foundation
import os

public protocol FaceDetectionServicing: CameraFrameConsumer {
    var metrics: DetectionMetrics { get }
    func updateConfiguration(detectionInterval: TimeInterval, policy: DetectionPolicy)
    func setResultHandler(_ handler: (@Sendable (DetectionResult) -> Void)?)
    func resetThrottle()
}

/// Throttled face presence service bridging `CameraManager` frame callbacks and `VisionProcessor`.
///
/// Guarantees:
/// - Evaluates at most once per `detectionInterval` using monotonic timestamps before touching pixel data.
/// - Drops overlapping frames if an evaluation is already in progress (prevents memory growth).
/// - Never executes Vision inference on the main thread.
public final class FaceDetectionService: FaceDetectionServicing, @unchecked Sendable {
    private let processor: any VisionProcessing
    private let visionQueue = DispatchQueue(label: "com.presenceguard.vision.worker", qos: .utility)

    private struct State {
        var detectionInterval: TimeInterval
        var policy: DetectionPolicy
        var lastEvaluatedTimestamp: TimeInterval?
        var isEvaluating: Bool = false
        var metrics: DetectionMetrics = DetectionMetrics()
        var totalLatencyMs: Double = 0
        var resultHandler: (@Sendable (DetectionResult) -> Void)?
    }

    private let stateLock: OSAllocatedUnfairLock<State>

    public init(
        processor: any VisionProcessing = VisionProcessor(),
        detectionInterval: TimeInterval = PresenceConfiguration.default.detectionIntervalSeconds,
        policy: DetectionPolicy = .default
    ) {
        self.processor = processor
        self.stateLock = OSAllocatedUnfairLock(
            initialState: State(
                detectionInterval: max(0.5, detectionInterval),
                policy: policy
            )
        )
    }

    public var metrics: DetectionMetrics {
        stateLock.withLock { $0.metrics }
    }

    public func updateConfiguration(detectionInterval: TimeInterval, policy: DetectionPolicy) {
        stateLock.withLock { state in
            state.detectionInterval = max(0.5, detectionInterval)
            state.policy = policy
        }
    }

    public func setResultHandler(_ handler: (@Sendable (DetectionResult) -> Void)?) {
        stateLock.withLock { $0.resultHandler = handler }
    }

    public func resetThrottle() {
        stateLock.withLock { state in
            state.lastEvaluatedTimestamp = nil
        }
    }

    /// Consumes a live `CVPixelBuffer` synchronously on the camera's background serial queue.
    public func consumeFrame(_ pixelBuffer: CVPixelBuffer, monotonicTimestamp: TimeInterval) {
        // Safety guard: never allow synchronous Vision work on the main thread.
        if Thread.isMainThread {
            return
        }

        let decision: (shouldEvaluate: Bool, policy: DetectionPolicy) = stateLock.withLock { state in
            state.metrics.framesReceived += 1

            if state.isEvaluating {
                state.metrics.framesDroppedByThrottle += 1
                return (false, state.policy)
            }

            if let last = state.lastEvaluatedTimestamp,
               (monotonicTimestamp - last) < state.detectionInterval
            {
                state.metrics.framesDroppedByThrottle += 1
                return (false, state.policy)
            }

            state.lastEvaluatedTimestamp = monotonicTimestamp
            state.isEvaluating = true
            return (true, state.policy)
        }

        guard decision.shouldEvaluate else { return }

        let result = processor.analyze(
            pixelBuffer: pixelBuffer,
            monotonicTimestamp: monotonicTimestamp,
            policy: decision.policy
        )

        let handler = stateLock.withLock { state -> (@Sendable (DetectionResult) -> Void)? in
            state.isEvaluating = false
            state.metrics.framesEvaluated += 1
            state.metrics.lastLatencyMs = result.processingLatencyMs
            state.totalLatencyMs += result.processingLatencyMs
            state.metrics.averageLatencyMs = state.totalLatencyMs / Double(state.metrics.framesEvaluated)
            state.metrics.lastAmbientLuminance = result.ambientLuminance
            state.metrics.isLowLight = result.isLowLight
            return state.resultHandler
        }

        handler?(result)
    }

    /// Convenience off-main-thread entry point for standalone evaluation and integration testing.
    public func evaluateOffMainThread(
        pixelBuffer: CVPixelBuffer,
        monotonicTimestamp: TimeInterval
    ) async -> DetectionResult {
        let policy = stateLock.withLock { $0.policy }
        let box = UncheckedPixelBufferBox(pixelBuffer: pixelBuffer)
        return await withCheckedContinuation { continuation in
            visionQueue.async { [processor] in
                precondition(!Thread.isMainThread, "Vision evaluation must never run on the main thread.")
                let result = processor.analyze(
                    pixelBuffer: box.pixelBuffer,
                    monotonicTimestamp: monotonicTimestamp,
                    policy: policy
                )
                continuation.resume(returning: result)
            }
        }
    }
}

private struct UncheckedPixelBufferBox: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
}
