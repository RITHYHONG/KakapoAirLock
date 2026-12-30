import Foundation
import Testing
@testable import PresenceGuardCore

@Suite("Configuration & Settings Persistence Tests")
struct ConfigurationAndSettingsTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.presenceguard.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test("Default configuration exposes safe privacy-first defaults")
    func defaultConfigurationValues() {
        let config = PresenceConfiguration.default
        #expect(config.isMonitoringEnabled == true)
        #expect(config.absenceTimeout == .threeMinutes)
        #expect(config.detectionIntervalSeconds == 2.0)
        #expect(config.supplementaryActivityMode == .graceExtension)
        #expect(config.maxActivityOverrideSeconds == 60.0)
        #expect(config.cameraErrorFallback == .pauseAndNotify)
        #expect(config.screenLockMethod == .immediate)
    }

    @Test("Validation clamps out-of-bounds values safely")
    func validationClampsInvalidRanges() {
        var config = PresenceConfiguration.default
        config.detectionIntervalSeconds = 0.01
        config.maxActivityOverrideSeconds = 99999
        config.recentActivityThresholdSeconds = -5
        config.absenceDebounceSeconds = 999
        config.presenceConfirmationFrames = 0
        config.minFaceConfidence = 5.0
        config.startupGraceSeconds = 0.1
        config.selectedCameraID = "   "

        let validated = config.validated()
        #expect(validated.detectionIntervalSeconds == 0.5)
        #expect(validated.maxActivityOverrideSeconds == 300.0)
        #expect(validated.recentActivityThresholdSeconds == 1.0)
        #expect(validated.absenceDebounceSeconds == 15.0)
        #expect(validated.presenceConfirmationFrames == 1)
        #expect(validated.minFaceConfidence == 0.95)
        #expect(validated.startupGraceSeconds == 2.0)
        #expect(validated.selectedCameraID == nil)
    }

    @Test("SettingsStore persists changes across fresh instances")
    @MainActor
    func settingsPersistenceAcrossRestarts() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store1 = SettingsStore(userDefaults: defaults)
        store1.configuration.absenceTimeout = .fiveMinutes
        store1.configuration.detectionIntervalSeconds = 1.0
        store1.configuration.selectedCameraID = "camera-built-in-1"
        store1.configuration.supplementaryActivityMode = .disabled
        store1.configuration.showDesktopNotifications = false
        store1.configuration.enableSoundNotifications = true
        store1.configuration.launchAtLogin = true

        let store2 = SettingsStore(userDefaults: defaults)
        #expect(store2.configuration.absenceTimeout == .fiveMinutes)
        #expect(store2.configuration.detectionIntervalSeconds == 1.0)
        #expect(store2.configuration.selectedCameraID == "camera-built-in-1")
        #expect(store2.configuration.supplementaryActivityMode == .disabled)
        #expect(store2.configuration.showDesktopNotifications == false)
        #expect(store2.configuration.enableSoundNotifications == true)
        #expect(store2.configuration.launchAtLogin == true)
    }

    @Test("SettingsStore recovers gracefully from corrupted persisted data")
    @MainActor
    func corruptedDataFallsBackToDefaults() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("not valid json".utf8), forKey: SettingsStore.storageKey)
        let store = SettingsStore(userDefaults: defaults)
        #expect(store.configuration == .default)
    }

    @Test("SettingsStore resetToDefaults clears stored overrides")
    @MainActor
    func resetToDefaultsRestoresBaseline() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(userDefaults: defaults)
        store.configuration.absenceTimeout = .fifteenMinutes
        store.resetToDefaults()

        let reloaded = SettingsStore(userDefaults: defaults)
        #expect(reloaded.configuration == .default)
    }

    @Test("DurationFormatter formats minute and second countdowns cleanly")
    func durationFormatterOutput() {
        #expect(DurationFormatter.countdownString(seconds: 0) == "0s")
        #expect(DurationFormatter.countdownString(seconds: 9.2) == "10s")
        #expect(DurationFormatter.countdownString(seconds: 60) == "1:00")
        #expect(DurationFormatter.countdownString(seconds: 125) == "2:05")
    }

    @Test("Menu bar indicator reflects Green, Yellow, Red, and Gray states")
    func menuBarIndicatorMapping() {
        #expect(PresenceState.present.menuBarIndicator(imminentThreshold: 10) == .green)
        #expect(PresenceState.possiblyAway(elapsed: 10, remaining: 50).menuBarIndicator(imminentThreshold: 10) == .yellow)
        #expect(PresenceState.possiblyAway(elapsed: 52, remaining: 8).menuBarIndicator(imminentThreshold: 10) == .red)
        #expect(PresenceState.away.menuBarIndicator(imminentThreshold: 10) == .red)
        #expect(PresenceState.locking.menuBarIndicator(imminentThreshold: 10) == .red)
        #expect(PresenceState.locked.menuBarIndicator(imminentThreshold: 10) == .gray)
        #expect(PresenceState.paused(until: nil).menuBarIndicator(imminentThreshold: 10) == .gray)
        #expect(PresenceState.error(.cameraUnavailable).menuBarIndicator(imminentThreshold: 10) == .gray)
    }
}
