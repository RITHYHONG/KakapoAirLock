import SwiftUI

/// Compact native macOS status badge matching MenuBarIndicator semantics.
public struct StatusBadge: View {
    private let title: String
    private let indicator: MenuBarIndicator

    public init(title: String, indicator: MenuBarIndicator) {
        self.title = title
        self.indicator = indicator
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(dotColor.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var dotColor: Color {
        switch indicator {
        case .green: return .green
        case .yellow: return .yellow
        case .red: return .red
        case .gray: return .secondary
        }
    }
}
