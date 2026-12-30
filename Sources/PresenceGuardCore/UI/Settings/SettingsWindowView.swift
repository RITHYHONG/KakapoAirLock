import SwiftUI

/// Production native macOS Settings window with General, Detection, Privacy, and About tabs.
public struct SettingsWindowView: View {
    private let coordinator: PresenceCoordinator
    private let loginItemManager: any LoginItemManaging
    private let permissionManager: any CameraPermissionManaging
    private let lockManager: ScreenLockManager

    public init(
        coordinator: PresenceCoordinator,
        loginItemManager: any LoginItemManaging,
        permissionManager: any CameraPermissionManaging,
        lockManager: ScreenLockManager
    ) {
        self.coordinator = coordinator
        self.loginItemManager = loginItemManager
        self.permissionManager = permissionManager
        self.lockManager = lockManager
    }

    public var body: some View {
        TabView {
            GeneralSettingsView(
                settingsStore: coordinator.settingsStore,
                coordinator: coordinator,
                loginItemManager: loginItemManager,
                lockManager: lockManager
            )
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            DetectionSettingsView(
                settingsStore: coordinator.settingsStore,
                coordinator: coordinator,
                permissionManager: permissionManager
            )
            .tabItem {
                Label("Detection", systemImage: "camera.viewfinder")
            }

            PrivacySettingsView(
                coordinator: coordinator,
                activityStore: coordinator.activityStore
            )
            .tabItem {
                Label("Privacy", systemImage: "hand.raised")
            }

            DiagnosticsSettingsView(coordinator: coordinator)
                .tabItem {
                    Label("Diagnostics", systemImage: "waveform.path.ecg")
                }

            AboutSettingsView(
                coordinator: coordinator,
                settingsStore: coordinator.settingsStore
            )
            .tabItem {
                Label("About", systemImage: "info.circle")
            }
        }
        .frame(width: 580, height: 520)
        .padding(.top, 6)
    }
}

public enum AppVersionInfo {
    public static var shortVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    public static var buildVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }
}
