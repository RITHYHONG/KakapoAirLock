import SwiftUI

/// Detection settings pane: camera selector, timeout, interval, supplementary signals, and safe fallback.
public struct DetectionSettingsView: View {
    @Bindable private var settingsStore: SettingsStore
    private let coordinator: PresenceCoordinator
    private let permissionManager: any CameraPermissionManaging

    @State private var permissionStatus: CameraAuthorizationStatus = .notDetermined

    private let overrideDurations: [(label: String, seconds: TimeInterval)] = [
        ("30 seconds", 30),
        ("1 minute", 60),
        ("2 minutes", 120),
        ("5 minutes", 300)
    ]

    private let debounceOptions: [(label: String, seconds: TimeInterval)] = [
        ("2 seconds", 2),
        ("3 seconds (Recommended)", 3),
        ("5 seconds", 5),
        ("8 seconds", 8)
    ]

    public init(
        settingsStore: SettingsStore,
        coordinator: PresenceCoordinator,
        permissionManager: any CameraPermissionManaging
    ) {
        self.settingsStore = settingsStore
        self.coordinator = coordinator
        self.permissionManager = permissionManager
    }

    public var body: some View {
        Form {
            Section("Camera") {
                HStack {
                    Picker("Camera source", selection: $settingsStore.configuration.selectedCameraID) {
                        Text("Automatic (Built-in preferred)").tag(String?.none)
                        ForEach(coordinator.availableCameras) { camera in
                            Text(cameraLabel(camera)).tag(Optional(camera.id))
                        }
                    }
                    .onChange(of: settingsStore.configuration.selectedCameraID) { _, _ in
                        coordinator.applyConfigurationChanges()
                    }

                    Button("Refresh") {
                        coordinator.refreshCameras()
                        permissionStatus = permissionManager.authorizationStatus()
                    }
                }

                LabeledContent("Camera permission", value: permissionStatus.displayName)

                if permissionStatus == .denied {
                    Button("Open macOS Camera Privacy Settings…") {
                        permissionManager.openSystemPrivacySettings()
                    }
                } else if permissionStatus == .notDetermined {
                    Button("Request Camera Permission") {
                        Task {
                            permissionStatus = await permissionManager.requestAccess()
                        }
                    }
                }
            }

            Section("Timing & Sensitivity") {
                Picker("Absence timeout", selection: $settingsStore.configuration.absenceTimeout) {
                    ForEach(AbsenceTimeoutOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .onChange(of: settingsStore.configuration.absenceTimeout) { _, _ in
                    coordinator.applyConfigurationChanges()
                }

                Picker("Detection interval", selection: $settingsStore.configuration.detectionIntervalSeconds) {
                    ForEach(DetectionIntervalOption.allCases) { option in
                        Text(option.displayName).tag(option.seconds)
                    }
                }
                .onChange(of: settingsStore.configuration.detectionIntervalSeconds) { _, _ in
                    coordinator.applyConfigurationChanges()
                }

                Picker("Absence debounce", selection: $settingsStore.configuration.absenceDebounceSeconds) {
                    ForEach(debounceOptions, id: \.seconds) { item in
                        Text(item.label).tag(item.seconds)
                    }
                }
                .onChange(of: settingsStore.configuration.absenceDebounceSeconds) { _, _ in
                    coordinator.applyConfigurationChanges()
                }

                Stepper(
                    "Return confirmation frames: \(settingsStore.configuration.presenceConfirmationFrames)",
                    value: $settingsStore.configuration.presenceConfirmationFrames,
                    in: 1...3
                )
                .onChange(of: settingsStore.configuration.presenceConfirmationFrames) { _, _ in
                    coordinator.applyConfigurationChanges()
                }
            }

            Section("Supplementary Keyboard & Mouse Signals") {
                Picker("Activity signal behavior", selection: $settingsStore.configuration.supplementaryActivityMode) {
                    ForEach(SupplementaryActivityMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: settingsStore.configuration.supplementaryActivityMode) { _, _ in
                    coordinator.applyConfigurationChanges()
                }

                if settingsStore.configuration.supplementaryActivityMode != .disabled {
                    Picker("Maximum activity override", selection: $settingsStore.configuration.maxActivityOverrideSeconds) {
                        ForEach(overrideDurations, id: \.seconds) { item in
                            Text(item.label).tag(item.seconds)
                        }
                    }
                    .onChange(of: settingsStore.configuration.maxActivityOverrideSeconds) { _, _ in
                        coordinator.applyConfigurationChanges()
                    }
                }

                Text(settingsStore.configuration.supplementaryActivityMode.descriptionText + " Input never indefinitely overrides missing-camera detection and never records keystrokes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Safe Failure Fallback") {
                Picker("When camera is unavailable", selection: $settingsStore.configuration.cameraErrorFallback) {
                    ForEach(CameraErrorFallbackBehavior.allCases) { behavior in
                        Text(behavior.displayName).tag(behavior)
                    }
                }
                .onChange(of: settingsStore.configuration.cameraErrorFallback) { _, _ in
                    coordinator.applyConfigurationChanges()
                }

                Text("PresenceGuard never assumes you are away if the camera disconnects or fails.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            coordinator.refreshCameras()
            permissionStatus = permissionManager.authorizationStatus()
        }
    }

    private func cameraLabel(_ camera: CameraDeviceInfo) -> String {
        if camera.isBuiltIn {
            return "\(camera.name) (Built-in)"
        }
        if camera.isContinuityCamera {
            return "\(camera.name) (Continuity)"
        }
        return camera.name
    }
}
