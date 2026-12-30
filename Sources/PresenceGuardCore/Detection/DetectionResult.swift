import Foundation

/// Tuning policy controlling face presence acceptance and low-light sensitivity.
public struct DetectionPolicy: Equatable, Sendable {
    public var minConfidence: Float
    public var lowLightMinConfidence: Float
    public var minFaceNormalizedWidth: Double
    public var minFaceNormalizedHeight: Double
    public var lowLightLuminanceThreshold: Double

    public init(
        minConfidence: Float = 0.45,
        lowLightMinConfidence: Float = 0.30,
        minFaceNormalizedWidth: Double = 0.03,
        minFaceNormalizedHeight: Double = 0.03,
        lowLightLuminanceThreshold: Double = 0.18
    ) {
        self.minConfidence = min(max(minConfidence, 0.1), 0.95)
        self.lowLightMinConfidence = min(max(lowLightMinConfidence, 0.1), self.minConfidence)
        self.minFaceNormalizedWidth = max(0.01, minFaceNormalizedWidth)
        self.minFaceNormalizedHeight = max(0.01, minFaceNormalizedHeight)
        self.lowLightLuminanceThreshold = min(max(lowLightLuminanceThreshold, 0.05), 0.5)
    }

    public init(configuration: PresenceConfiguration) {
        self.init(
            minConfidence: configuration.minFaceConfidence,
            lowLightMinConfidence: max(0.25, configuration.minFaceConfidence - 0.15)
        )
    }

    public static let `default` = DetectionPolicy()
}

/// Privacy-safe scalar output from a single Vision presence check.
/// Contains NO pixel data, NO facial landmarks, and NO biometric identity representations.
public struct DetectionResult: Equatable, Sendable {
    public let timestamp: Date
    public let monotonicTimestamp: TimeInterval
    public let faceDetected: Bool
    public let faceCount: Int
    public let maxConfidence: Float
    public let largestFaceRelativeArea: Double
    public let ambientLuminance: Double
    public let isLowLight: Bool
    public let processingLatencyMs: Double
    public let error: PresenceError?

    public init(
        timestamp: Date = Date(),
        monotonicTimestamp: TimeInterval,
        faceDetected: Bool,
        faceCount: Int = 0,
        maxConfidence: Float = 0,
        largestFaceRelativeArea: Double = 0,
        ambientLuminance: Double = 0.5,
        isLowLight: Bool = false,
        processingLatencyMs: Double = 0,
        error: PresenceError? = nil
    ) {
        self.timestamp = timestamp
        self.monotonicTimestamp = monotonicTimestamp
        self.faceDetected = faceDetected
        self.faceCount = faceCount
        self.maxConfidence = maxConfidence
        self.largestFaceRelativeArea = largestFaceRelativeArea
        self.ambientLuminance = ambientLuminance
        self.isLowLight = isLowLight
        self.processingLatencyMs = processingLatencyMs
        self.error = error
    }
}

/// Lightweight telemetry counters for diagnostics and performance verification.
public struct DetectionMetrics: Equatable, Sendable {
    public var framesReceived: UInt64
    public var framesEvaluated: UInt64
    public var framesDroppedByThrottle: UInt64
    public var lastLatencyMs: Double
    public var averageLatencyMs: Double
    public var lastAmbientLuminance: Double
    public var isLowLight: Bool

    public init(
        framesReceived: UInt64 = 0,
        framesEvaluated: UInt64 = 0,
        framesDroppedByThrottle: UInt64 = 0,
        lastLatencyMs: Double = 0,
        averageLatencyMs: Double = 0,
        lastAmbientLuminance: Double = 0.5,
        isLowLight: Bool = false
    ) {
        self.framesReceived = framesReceived
        self.framesEvaluated = framesEvaluated
        self.framesDroppedByThrottle = framesDroppedByThrottle
        self.lastLatencyMs = lastLatencyMs
        self.averageLatencyMs = averageLatencyMs
        self.lastAmbientLuminance = lastAmbientLuminance
        self.isLowLight = isLowLight
    }
}
