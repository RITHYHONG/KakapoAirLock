import SwiftUI

/// General settings pane: login item, auto-start, notifications, and native lock strategy.
public struct GeneralSettingsView: View {
    @Bindable private var settingsStore: SettingsStore
    private let coordinator: PresenceCoordinator
    private let loginItemManager: any LoginItemManaging
    private let lockManager: ScreenLockManager

    @State private var loginItemStatus: LoginItemStatus = .disabled
    @State private var loginItemError: String?

    public init(
        settingsStore: SettingsStore,
        coordinator: PresenceCoordinator,
        loginItemManager: any LoginItemManaging,
        lockManager: ScreenLockManager
    ) {
        self.settingsStore = settingsStore
        self.coordinator = coordinator
        self.loginItemManager = loginItemManager
        self.lockManager = lockManager
    }

    public var body: some View {
        Form {
            Section("Monitoring") {
                Toggle("Start monitoring automatically at launch", isOn: $settingsStore.configuration.startMonitoringAutomatically)
                Toggle("Resume monitoring automatically after unlock", isOn: $settingsStore.configuration.autoResumeAfterUnlock)
            }

            Section("Startup") {
                Toggle("Launch PresenceGuard at login", isOn: Binding(
                    get: { settingsStore.configuration.launchAtLogin },
                    set: { newValue in
                        settingsStore.configuration.launchAtLogin = newValue
                        do {
                            loginItemStatus = try loginItemManager.setEnabled(newValue)
                            loginItemError = nil
                        } catch {
                            loginItemError = error.localizedDescription
                            loginItemStatus = loginItemManager.currentStatus()
                        }
                    }
                ))
                LabeledContent("Login item status", value: loginItemStatus.displayText)
                if let loginItemError {
                    Text(loginItemError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Notifications") {
                Toggle("Show desktop notifications", isOn: $settingsStore.configuration.showDesktopNotifications)
                Toggle("Enable notification sounds", isOn: $settingsStore.configuration.enableSoundNotifications)
                    .disabled(!settingsStore.configuration.showDesktopNotifications)
            }

            Section("Screen Lock Mechanism") {
                Picker("Lock method", selection: $settingsStore.configuration.screenLockMethod) {
                    ForEach(ScreenLockMethod.allCases) { method in
                        Text(method.displayName).tag(method)
                    }
                }
                .onChange(of: settingsStore.configuration.screenLockMethod) { _, _ in
                    coordinator.applyConfigurationChanges()
                }

                LabeledContent(
                    "Immediate lock support",
                    value: lockManager.isImmediateLockSupported ? "Available" : "Using pmset fallback"
                )

                Text("PresenceGuard locks your active macOS session directly without logging out, shutting down, or simulating keyboard shortcuts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loginItemStatus = loginItemManager.currentStatus()
            if loginItemStatus == .enabled {
                settingsStore.configuration.launchAtLogin = true
            }
        }
    }
}
