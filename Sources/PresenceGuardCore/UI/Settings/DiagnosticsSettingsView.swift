import SwiftUI

/// Live scalar diagnostics and session-only Dry-Run verification panel.
/// Samples memory & HID idle ONLY while visible (`.task` cancels automatically when closed)
/// and NEVER displays, captures, or stores camera images.
public struct DiagnosticsSettingsView: View {
    @Bindable private var coordinator: PresenceCoordinator

    @State private var memoryFootprintMB: Double = ProcessMetricsSampler.currentPhysicalFootprintMB()
    @State private var liveHIDIdleSeconds: TimeInterval?
    @State private var showLockTestConfirmation = false
    @State private var isTestingLock = false
    @State private var lastLockTestStatus: String?
    @State private var lastLockTestWasError = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()

    public init(coordinator: PresenceCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        Form {
            Section("Verification Mode (Session Only)") {
                Toggle(
                    "Enable Dry-Run Lock Mode",
                    isOn: $coordinator.isDryRunLockEnabled
                )

                Text("Dry-Run suppresses actual macOS screen locks when countdowns expire so you can safely tune detection and lighting. Automatically resets to Off when PresenceGuard restarts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if coordinator.dryRunLockCount > 0 {
                    LabeledContent("Simulated locks this session", value: "\(coordinator.dryRunLockCount)")
                    if let lastSimulated = coordinator.lastDryRunLockAt {
                        LabeledContent("Last simulated lock", value: Self.timeFormatter.string(from: lastSimulated))
                    }
                }

                HStack {
                    Button(coordinator.isDryRunLockEnabled ? "Simulate Screen Lock Now…" : "Test Screen Lock Now…") {
                        showLockTestConfirmation = true
                    }
                    .disabled(isTestingLock)

                    if case .paused = coordinator.state {
                        Button("Resume Monitoring") {
                            coordinator.resumeMonitoring()
                        }
                    }

                    Spacer()
                }

                if let status = lastLockTestStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(lastLockTestWasError ? .red : .secondary)
                }
            }

            Section("Live Presence & Sensor Telemetry (Scalar Only)") {
                LabeledContent("State") {
                    StatusBadge(
                        title: coordinator.state.displayTitle,
                        indicator: coordinator.menuBarIndicator
                    )
                }

                if let remaining = coordinator.state.remainingCountdownSeconds {
                    LabeledContent("Countdown remaining", value: DurationFormatter.countdownString(seconds: remaining))
                }

                if let detection = coordinator.lastDetectionResult {
                    LabeledContent("Face detected", value: detection.faceDetected ? "Yes (\(detection.faceCount))" : "No")
                    LabeledContent(
                        "Detection confidence",
                        value: detection.faceDetected
                            ? String(format: "%.0f%% (area %.1f%%)", detection.maxConfidence * 100.0, detection.largestFaceRelativeArea * 100.0)
                            : "—"
                    )
                    LabeledContent(
                        "Ambient lighting",
                        value: String(
                            format: "%.0f%% (%@)",
                            detection.ambientLuminance * 100.0,
                            detection.isLowLight ? "Low light" : "Normal"
                        )
                    )
                } else {
                    LabeledContent("Face detected", value: "Waiting for frame…")
                }

                LabeledContent("Keyboard / mouse idle", value: hidIdleDisplay)
            }

            Section("Apple Silicon Efficiency Telemetry") {
                let metrics = coordinator.lastDetectionMetrics
                LabeledContent(
                    "App memory footprint",
                    value: String(format: "%.1f MB (target 50–100 MB active)", memoryFootprintMB)
                )
                LabeledContent(
                    "Vision latency (last / avg)",
                    value: metrics.framesEvaluated > 0
                        ? String(format: "%.1f ms / %.1f ms", metrics.lastLatencyMs, metrics.averageLatencyMs)
                        : "—"
                )
                LabeledContent(
                    "Frames evaluated / received",
                    value: "\(metrics.framesEvaluated) / \(metrics.framesReceived) (\(metrics.framesDroppedByThrottle) skipped)"
                )
            }
        }
        .formStyle(.grouped)
        .task {
            // Pull-based 1-second refresh ONLY while the Diagnostics tab is visible.
            while !Task.isCancelled {
                memoryFootprintMB = ProcessMetricsSampler.currentPhysicalFootprintMB()
                liveHIDIdleSeconds = coordinator.sampleLiveHIDIdleSeconds()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        .confirmationDialog(
            coordinator.isDryRunLockEnabled
                ? "Simulate screen lock in Dry-Run mode?"
                : "Lock your Mac immediately to test screen lock?",
            isPresented: $showLockTestConfirmation,
            titleVisibility: .visible
        ) {
            Button(
                coordinator.isDryRunLockEnabled ? "Simulate Lock" : "Lock Screen Now",
                role: coordinator.isDryRunLockEnabled ? nil : .destructive
            ) {
                runManualLockTest()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if coordinator.isDryRunLockEnabled {
                Text("Dry-Run mode is enabled. PresenceGuard will log and notify a simulated lock without locking macOS.")
            } else {
                Text("PresenceGuard will invoke \(coordinator.settingsStore.configuration.screenLockMethod.displayName) immediately. Your open apps and files remain untouched.")
            }
        }
    }

    private var hidIdleDisplay: String {
        guard let idle = liveHIDIdleSeconds ?? coordinator.lastHIDIdleSeconds else {
            return "Unavailable"
        }
        var suffix = ""
        if coordinator.isActivityOverrideActive {
            suffix = " (grace active)"
        } else if coordinator.isActivityOverrideExhausted {
            suffix = " (grace cap reached)"
        }
        return String(format: "%.1fs%@", idle, suffix)
    }

    private func runManualLockTest() {
        isTestingLock = true
        lastLockTestStatus = nil
        lastLockTestWasError = false
        Task {
            let result = await coordinator.triggerManualScreenLockTest()
            isTestingLock = false
            switch result {
            case .success:
                lastLockTestWasError = false
                lastLockTestStatus = coordinator.isDryRunLockEnabled
                    ? "Dry-Run lock simulated successfully at \(Self.timeFormatter.string(from: Date()))."
                    : "Screen lock action completed successfully."
            case .failure(let error):
                lastLockTestWasError = true
                lastLockTestStatus = error.localizedDescription
            }
        }
    }
}
