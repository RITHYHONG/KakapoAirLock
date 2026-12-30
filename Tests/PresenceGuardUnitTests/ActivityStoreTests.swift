import Foundation
import Testing
@testable import PresenceGuardCore

@Suite("ActivityStore Diagnostic Ring Buffer Tests")
struct ActivityStoreTests {
    @Test("ActivityStore enforces maximum ring buffer size and persists cleanly")
    @MainActor
    func ringBufferAndPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PresenceGuardTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("diagnostics.json")

        let store = ActivityStore(maxEntries: 15, persistenceURL: fileURL)
        for index in 1...25 {
            store.record(category: .stateTransition, message: "Event \(index)")
        }

        #expect(store.events.count == 15)
        #expect(store.events.first?.message == "Event 11")
        #expect(store.events.last?.message == "Event 25")

        let reloaded = ActivityStore(maxEntries: 15, persistenceURL: fileURL)
        #expect(reloaded.events.count == 15)
        #expect(reloaded.events.last?.message == "Event 25")

        reloaded.clear()
        #expect(reloaded.events.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }
}
