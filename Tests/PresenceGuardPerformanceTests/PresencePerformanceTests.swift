import CoreVideo
import Darwin
import Foundation
import Testing
@testable import PresenceGuardCore

private func currentProcessCPUTimeSeconds() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
    let sys = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
    return user + sys
}

private func makeBenchmarkYUV420(width: Int = 640, height: Int = 480, yValue: UInt8 = 150) throws -> CVPixelBuffer {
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
        throw NSError(domain: "PresencePerformanceTests", code: Int(status))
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

@Suite("PresenceGuard Performance & Stability Benchmarks")
struct PresencePerformanceTests {
    @Test("Long-running state machine soak (25,000 events) stays fast with minimal memory delta")
    func stateMachineLongRunningSoak() {
        let startMem = ProcessMetricsSampler.currentPhysicalFootprintMB()
        let startTime = ProcessInfo.processInfo.systemUptime
        let baseDate = Date(timeIntervalSince1970: 1_760_000_000)

        var sm = PresenceStateMachine(configuration: .default, initialState: .present)
        var t: TimeInterval = 0

        for step in 0..<25_000 {
            t += 2.0
            let present = (step % 7) != 0
            let detection = DetectionResult(
                timestamp: baseDate.addingTimeInterval(t),
                monotonicTimestamp: t,
                faceDetected: present,
                faceCount: present ? 1 : 0,
                maxConfidence: present ? 0.9 : 0
            )
            _ = sm.handle(.detectionReceived(detection, hidIdleSeconds: 15.0), monotonicNow: t, wallNow: baseDate.addingTimeInterval(t))
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - startTime
        let endMem = ProcessMetricsSampler.currentPhysicalFootprintMB()
        let deltaMB = max(0, endMem - startMem)

        print(String(format: "[BENCH] StateMachine 25k events: elapsed=%.3fs memStart=%.2fMB memEnd=%.2fMB delta=%.2fMB", elapsed, startMem, endMem, deltaMB))
        #expect(elapsed < 1.5)
        #expect(deltaMB < 10.0)
    }

    @Test("AbsenceTimer cancels all tasks cleanly with zero lingering timers")
    @MainActor
    func timerResourceRelease() async {
        let timer = AbsenceTimer()
        timer.startCountdownTicker(intervalSeconds: 0.2) {}
        timer.schedulePauseResume(until: Date().addingTimeInterval(60)) {}
        timer.scheduleStartupGrace(seconds: 60) {}
        timer.startHIDFallbackTicker(intervalSeconds: 1.0) {}

        #expect(timer.isCountdownRunning == true)
        #expect(timer.isPauseResumeScheduled == true)
        #expect(timer.isStartupGraceScheduled == true)
        #expect(timer.isHIDFallbackRunning == true)

        timer.cancelAll()

        #expect(timer.isCountdownRunning == false)
        #expect(timer.isPauseResumeScheduled == false)
        #expect(timer.isStartupGraceScheduled == false)
        #expect(timer.isHIDFallbackRunning == false)
    }

    @Test("Apple Vision steady-state latency, CPU cost, and memory stability across 40 frames")
    func visionSteadyStateBenchmark() async throws {
        let processor = VisionProcessor()
        let service = FaceDetectionService(processor: processor, detectionInterval: 0.5)
        let frame = try makeBenchmarkYUV420(width: 640, height: 480, yValue: 165)

        // Diagnostics probe (non-destructive)
        let loginAvail = LoginFrameworkLockExecutor().isAvailable()
        let pmsetAvail = DisplaySleepLockExecutor().isAvailable()
        let cameras = CameraManager().availableCameras()
        let camPerm = CameraPermissionManager().authorizationStatus()
        let hidIdle = ActivityMonitor().secondsSinceLastUserInput()
        print("[PROBE] SACLockScreenImmediate=\(loginAvail) pmset=\(pmsetAvail) cameras=\(cameras.map(\.name)) camAuth=\(camPerm.displayName) hidIdle=\(hidIdle.map { String(format: "%.2fs", $0) } ?? "nil")")

        // Warm-up (first Vision inference loads Espresso/ANE graph)
        let memBeforeWarmup = ProcessMetricsSampler.currentPhysicalFootprintMB()
        let warmResult = await service.evaluateOffMainThread(pixelBuffer: frame, monotonicTimestamp: 0.0)
        #expect(warmResult.error == nil)
        let memAfterWarmup = ProcessMetricsSampler.currentPhysicalFootprintMB()

        // Steady-state 40-frame run
        let iterations = 40
        var latencies: [Double] = []
        latencies.reserveCapacity(iterations)

        let cpuBefore = currentProcessCPUTimeSeconds()
        let wallBefore = ProcessInfo.processInfo.systemUptime

        for i in 1...iterations {
            let result = await service.evaluateOffMainThread(
                pixelBuffer: frame,
                monotonicTimestamp: Double(i) * 2.0
            )
            #expect(result.error == nil)
            latencies.append(result.processingLatencyMs)
        }

        let wallElapsed = ProcessInfo.processInfo.systemUptime - wallBefore
        let cpuElapsed = max(0, currentProcessCPUTimeSeconds() - cpuBefore)
        let memAfterRun = ProcessMetricsSampler.currentPhysicalFootprintMB()

        let sorted = latencies.sorted()
        let meanMs = latencies.reduce(0, +) / Double(latencies.count)
        let p50Ms = sorted[sorted.count / 2]
        let p95Ms = sorted[Int(Double(sorted.count - 1) * 0.95)]
        let maxMs = sorted.last ?? 0
        let cpuMsPerEval = (cpuElapsed / Double(iterations)) * 1000.0
        let amortizedCPUAt2s = (cpuMsPerEval / 2000.0) * 100.0
        let amortizedCPUAt1s = (cpuMsPerEval / 1000.0) * 100.0
        let steadyMemDeltaMB = max(0, memAfterRun - memAfterWarmup)

        print(String(format: "[BENCH] Vision cold=%.2fms | warm(%d frames): mean=%.2fms p50=%.2fms p95=%.2fms max=%.2fms | wall=%.3fs cpu=%.3fs (%.2fms CPU/eval -> ~%.2f%% CPU @2s, ~%.2f%% CPU @1s)",
                     warmResult.processingLatencyMs, iterations, meanMs, p50Ms, p95Ms, maxMs, wallElapsed, cpuElapsed, cpuMsPerEval, amortizedCPUAt2s, amortizedCPUAt1s))
        print(String(format: "[BENCH] Memory phys_footprint: preWarm=%.2fMB postWarm=%.2fMB post40=%.2fMB steadyDelta=%.2fMB",
                     memBeforeWarmup, memAfterWarmup, memAfterRun, steadyMemDeltaMB))

        #expect(meanMs < 150.0)
        #expect(steadyMemDeltaMB < 30.0)
        #expect(amortizedCPUAt2s < 5.0)
    }
}
