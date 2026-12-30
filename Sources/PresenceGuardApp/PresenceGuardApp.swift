import AppKit
import PresenceGuardCore
import SwiftUI

@main
struct PresenceGuardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuBarStatusView(
                coordinator: appDelegate.lifecycle.coordinator,
                permissionManager: appDelegate.lifecycle.permissionManager,
                onOpenSettings: {
                    openWindow(id: "settings")
                    NSApp.activate()
                },
                onQuit: {
                    appDelegate.lifecycle.applicationWillTerminate()
                    NSApp.terminate(nil)
                }
            )
        } label: {
            let indicator = appDelegate.lifecycle.coordinator.menuBarIndicator
            Image(nsImage: MenuBarIconRenderer.statusImage(for: indicator))
                .accessibilityLabel(MenuBarIconRenderer.accessibilityLabel(for: indicator))
        }
        .menuBarExtraStyle(.menu)

        Window("PresenceGuard Settings", id: "settings") {
            SettingsWindowView(
                coordinator: appDelegate.lifecycle.coordinator,
                loginItemManager: appDelegate.lifecycle.loginItemManager,
                permissionManager: appDelegate.lifecycle.permissionManager,
                lockManager: appDelegate.lifecycle.screenLockManager
            )
            .onAppear {
                NSApp.activate()
            }
        }
        .windowResizability(.contentSize)
    }
}
