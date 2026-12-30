import SwiftUI

/// About pane displaying build metadata, hardware compatibility, live detection telemetry, and defaults reset.
public struct AboutSettingsView: View {
    private let coordinator: PresenceCoordinator
    private let settingsStore: SettingsStore
    @State private var showResetConfirmation = false

    public init(coordinator: PresenceCoordinator, settingsStore: SettingsStore) {
        self.coordinator = coordinator
        self.settingsStore = settingsStore
    }

    public var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("PresenceGuard")
                            .font(.title3.weight(.semibold))
                        Text("Lightweight Local Presence & Auto-Lock Utility")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(
                        title: coordinator.state.displayTitle,
                        indicator: coordinator.menuBarIndicator
                    )
                }
                .padding(.vertical, 4)
            }

            Section("Application") {
                LabeledContent("Version", value: "\(AppVersionInfo.shortVersion) (Build \(AppVersionInfo.buildVersion))")
                LabeledContent("Architecture", value: Self.architectureLabel)
                LabeledContent("macOS Version", value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent("Minimum System", value: "macOS 14.0 (Apple Silicon Optimized)")
            }

            Section("Live Detection Telemetry") {
                let metrics = coordinator.lastDetectionMetrics
                LabeledContent("Frames evaluated", value: "\(metrics.framesEvaluated)")
                LabeledContent("Frames skipped by throttle", value: "\(metrics.framesDroppedByThrottle)")
                LabeledContent(
                    "Average Vision latency",
                    value: metrics.framesEvaluated > 0
                        ? String(format: "%.1f ms", metrics.averageLatencyMs)
                        : "—"
                )
                LabeledContent(
                    "Ambient lighting",
                    value: metrics.framesEvaluated > 0
                        ? (metrics.isLowLight ? "Low light" : "Normal")
                        : "—"
                )
            }

            Section {
                HStack {
                    Spacer()
                    Button("Reset Settings to Defaults…", role: .destructive) {
                        showResetConfirmation = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Reset all PresenceGuard settings to defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                settingsStore.resetToDefaults()
                coordinator.applyConfigurationChanges()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private static var architectureLabel: String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #elseif arch(x86_64)
        return "Intel (x86_64)"
        #else
        return "Unknown"
        #endif
    }
}
