import Foundation
import Observation

/// Non-sensitive operational diagnostic event categories.
/// Never stores camera frames, face coordinates, keystrokes, or biometric/identity information.
public enum DiagnosticEventCategory: String, Codable, Sendable {
    case lifecycle
    case stateTransition
    case camera
    case screenLock
    case permission
    case settings
}

public struct DiagnosticEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let category: DiagnosticEventCategory
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: DiagnosticEventCategory,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.message = message
    }
}

/// Bounded local diagnostic log store (ring buffer) for non-sensitive operational visibility.
@MainActor
@Observable
public final class ActivityStore {
    public private(set) var events: [DiagnosticEvent] = []
    public let maxEntries: Int
    private let persistenceURL: URL?

    public init(maxEntries: Int = 200, persistenceURL: URL? = nil) {
        self.maxEntries = max(10, maxEntries)
        self.persistenceURL = persistenceURL
        if let persistenceURL {
            self.events = Self.loadEvents(from: persistenceURL, limit: self.maxEntries)
        }
    }

    public func record(
        category: DiagnosticEventCategory,
        message: String,
        timestamp: Date = Date()
    ) {
        let entry = DiagnosticEvent(
            timestamp: timestamp,
            category: category,
            message: message
        )
        events.append(entry)
        if events.count > maxEntries {
            events.removeFirst(events.count - maxEntries)
        }
        persistIfConfigured()
    }

    public func clear() {
        events.removeAll()
        if let persistenceURL {
            try? FileManager.default.removeItem(at: persistenceURL)
        }
    }

    public static func defaultPersistenceURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("PresenceGuard", isDirectory: true)
        return dir.appendingPathComponent("diagnostics.json", isDirectory: false)
    }

    private func persistIfConfigured() {
        guard let persistenceURL else { return }
        let directory = persistenceURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(events) {
            try? data.write(to: persistenceURL, options: [.atomic])
        }
    }

    private static func loadEvents(from url: URL, limit: Int) -> [DiagnosticEvent] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([DiagnosticEvent].self, from: data) else {
            return []
        }
        if decoded.count > limit {
            return Array(decoded.suffix(limit))
        }
        return decoded
    }
}
