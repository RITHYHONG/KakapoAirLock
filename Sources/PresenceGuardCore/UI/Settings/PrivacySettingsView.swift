import SwiftUI

/// Privacy settings pane communicating PresenceGuard's local-only guarantees and live camera status.
public struct PrivacySettingsView: View {
    private let coordinator: PresenceCoordinator
    private let activityStore: ActivityStore

    public init(coordinator: PresenceCoordinator, activityStore: ActivityStore) {
        self.coordinator = coordinator
        self.activityStore = activityStore
    }

    public var body: some View {
        Form {
            Section("Privacy Guarantees") {
                LabeledContent("Processing") {
                    Text("100% Local on Apple Silicon")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Live Camera Status") {
                    StatusBadge(title: cameraStatusText, indicator: cameraIndicator)
                }
                LabeledContent("Video Recording") {
                    Text("Disabled — Never Recorded")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Image Storage") {
                    Text("None — Discarded Immediately in Memory")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Facial Recognition") {
                    Text("None — Presence Detection Only")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Network Access") {
                    Text("None — Works Completely Offline")
                        .foregroundStyle(.secondary)
                }
            }

            Section("How PresenceGuard Protects Your Privacy") {
                Text("PresenceGuard inspects low-resolution frames directly in RAM using Apple's local Vision framework solely to determine whether a human face is visible. Frames are immediately released after each check, never written to disk, and never transmitted over any network. The camera is completely shut down whenever your Mac is locked, asleep, or monitoring is paused.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Local Non-Sensitive Diagnostics (\(activityStore.events.count))") {
                if activityStore.events.isEmpty {
                    Text("No recent events recorded.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(activityStore.events.suffix(25).reversed()) { event in
                                DiagnosticRow(event: event)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)

                    HStack {
                        Spacer()
                        Button("Clear Diagnostic Log") {
                            activityStore.clear()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var cameraStatusText: String {
        switch coordinator.cameraState {
        case .stopped:
            return "Stopped (Released)"
        case .starting:
            return "Starting…"
        case .running(let device):
            return "Active — \(device.name)"
        case .interrupted:
            return "Interrupted"
        case .failed(let error):
            return error.shortTitle
        }
    }

    private var cameraIndicator: MenuBarIndicator {
        switch coordinator.cameraState {
        case .running: return .green
        case .starting, .interrupted: return .yellow
        case .stopped: return .gray
        case .failed: return .red
        }
    }
}
