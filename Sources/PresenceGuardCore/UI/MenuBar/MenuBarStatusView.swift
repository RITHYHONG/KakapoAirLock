import AppKit
import SwiftUI

/// Native macOS menu bar menu contents driven live by `PresenceCoordinator`.
public struct MenuBarStatusView: View {
    private let coordinator: PresenceCoordinator
    private let permissionManager: any CameraPermissionManaging
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    public init(
        coordinator: PresenceCoordinator,
        permissionManager: any CameraPermissionManaging,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.permissionManager = permissionManager
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
    }

    public var body: some View {
        Group {
            Text("Status: \(monitoringSummary)")
            Text("Presence: \(coordinator.state.displayTitle)")

            if let remaining = coordinator.state.remainingCountdownSeconds {
                Text("Locking in: \(DurationFormatter.countdownString(seconds: remaining))")
            } else {
                Text("Absence timeout: \(coordinator.settingsStore.configuration.absenceTimeout.displayName)")
            }

            if coordinator.isDryRunLockEnabled {
                Text("Mode: Dry-Run Active (Lock Simulated)")
                Button("Disable Dry-Run Mode") {
                    coordinator.isDryRunLockEnabled = false
                }
            }

            if coordinator.isLowLightDetected && coordinator.state.isCameraRequired {
                Text("Note: Low ambient light detected")
            } else if coordinator.isActivityOverrideActive {
                Text("Note: Keyboard/mouse grace active")
            } else if coordinator.isHIDFallbackActive {
                Text("Note: Using keyboard/mouse inactivity fallback")
            }

            if case .error(let error) = coordinator.state {
                Divider()
                Text(error.localizedDescription)
                if error == .cameraPermissionDenied {
                    Button("Open Camera Privacy Settings…") {
                        permissionManager.openSystemPrivacySettings()
                    }
                }
            }

            Divider()

            if isEffectivelyRunning {
                Button("Stop Monitoring") {
                    coordinator.stopMonitoring()
                }
            } else {
                Button("Start Monitoring") {
                    coordinator.startMonitoring()
                }
            }

            if case .paused = coordinator.state {
                Button("Resume Monitoring Now") {
                    coordinator.resumeMonitoring()
                }
            } else if case .error = coordinator.state {
                Button("Retry Monitoring") {
                    coordinator.resumeMonitoring()
                }
            }

            if coordinator.state != .locked {
                Divider()
                Button("Pause for 5 Minutes") {
                    coordinator.pause(forMinutes: 5)
                }
                Button("Pause for 15 Minutes") {
                    coordinator.pause(forMinutes: 15)
                }
                Button("Pause for 30 Minutes") {
                    coordinator.pause(forMinutes: 30)
                }
            }

            Divider()

            Button("Settings…") {
                onOpenSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("Quit PresenceGuard") {
                onQuit()
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private var isEffectivelyRunning: Bool {
        switch coordinator.state {
        case .initializing, .present, .possiblyAway, .away, .locking:
            return true
        case .locked, .paused, .error:
            return false
        }
    }

    private var monitoringSummary: String {
        switch coordinator.state {
        case .initializing: return "Starting"
        case .present, .possiblyAway, .away, .locking: return "Active"
        case .locked: return "Suspended (Locked)"
        case .paused: return "Paused"
        case .error: return "Paused Safely (Error)"
        }
    }
}
