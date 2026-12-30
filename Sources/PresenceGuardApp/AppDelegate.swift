import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let lifecycle = AppLifecycle()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy guarantees a clean menu-bar-only presence without a Dock icon.
        NSApp.setActivationPolicy(.accessory)
        lifecycle.applicationDidFinishLaunching()
    }

    func applicationWillTerminate(_ notification: Notification) {
        lifecycle.applicationWillTerminate()
    }
}
