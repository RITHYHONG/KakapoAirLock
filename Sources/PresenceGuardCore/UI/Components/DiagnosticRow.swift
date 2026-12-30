import SwiftUI

/// Displays a single non-sensitive local diagnostic record cleanly in Privacy settings.
public struct DiagnosticRow: View {
    private let event: DiagnosticEvent

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()

    public init(event: DiagnosticEvent) {
        self.event = event
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.timeFormatter.string(from: event.timestamp))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
            Text(event.message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
    }
}
