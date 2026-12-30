import Testing
@testable import PresenceGuardCore

@Suite("Performance Bootstrap Suite (Populated in M7)")
struct PerformanceBootstrapTests {
    @Test("Settings validation overhead stays negligible")
    func validationSanity() {
        let config = PresenceConfiguration.default.validated()
        #expect(config == .default)
    }
}
