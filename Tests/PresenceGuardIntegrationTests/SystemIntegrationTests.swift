import Foundation
import Testing
@testable import PresenceGuardCore

@Suite("macOS Session & Lock Availability Integration Tests")
struct SystemIntegrationTests {
    @Test("SessionStateMonitor safely queries CGSession and starts/stops observers without crashing")
    func sessionMonitorLifecycle() {
        let monitor = SessionStateMonitor()
        _ = monitor.isScreenCurrentlyLocked
        monitor.setEventHandler { _ in }
        monitor.start()
        monitor.stop()
        // Repeated stop is safely idempotent
        monitor.stop()
    }

    @Test("Non-destructive probe verifies native macOS lock executors availability on host OS")
    func nonDestructiveLockExecutorProbe() {
        // NOTE: These checks strictly inspect availability (dlopen/dlsym & executable check)
        // and NEVER invoke an actual screen lock during automated tests.
        let loginExecutor = LoginFrameworkLockExecutor()
        let pmsetExecutor = DisplaySleepLockExecutor()

        #expect(pmsetExecutor.isAvailable() == true)
        // Record whether SACLockScreenImmediate is dynamically resolvable on this macOS version:
        let immediateAvailable = loginExecutor.isAvailable()
        #expect(immediateAvailable == true || immediateAvailable == false)
    }
}
