import Foundation
import Observation

public protocol SettingsStoring: AnyObject, Sendable {
    @MainActor var configuration: PresenceConfiguration { get set }
    @MainActor func save(_ configuration: PresenceConfiguration)
    @MainActor func resetToDefaults()
}

/// Persistent UserDefaults-backed configuration store.
/// Uses explicit JSON serialization with clamping validation so corrupted defaults never break runtime behavior.
@MainActor
@Observable
public final class SettingsStore: SettingsStoring {
    public static let storageKey = "com.presenceguard.configuration.v1"

    private let defaults: UserDefaults
    private let key: String

    public var configuration: PresenceConfiguration {
        didSet {
            let validated = configuration.validated()
            if validated != configuration {
                configuration = validated
                return
            }
            persist(validated)
        }
    }

    public init(
        userDefaults: UserDefaults = .standard,
        key: String = SettingsStore.storageKey
    ) {
        self.defaults = userDefaults
        self.key = key
        self.configuration = Self.load(from: userDefaults, key: key)
    }

    public func save(_ configuration: PresenceConfiguration) {
        self.configuration = configuration.validated()
    }

    public func resetToDefaults() {
        defaults.removeObject(forKey: key)
        self.configuration = .default
    }

    private func persist(_ configuration: PresenceConfiguration) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(configuration) {
            defaults.set(data, forKey: key)
        }
    }

    private static func load(from defaults: UserDefaults, key: String) -> PresenceConfiguration {
        guard let data = defaults.data(forKey: key) else {
            return .default
        }
        let decoder = JSONDecoder()
        guard let decoded = try? decoder.decode(PresenceConfiguration.self, from: data) else {
            return .default
        }
        return decoded.validated()
    }
}
