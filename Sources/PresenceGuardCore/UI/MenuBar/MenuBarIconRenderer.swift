import AppKit
import SwiftUI

/// Renders crisp native macOS menu bar icons with explicit Green/Yellow/Red/Gray state semantics.
/// Uses distinct SF Symbol glyphs AND a status dot so states remain distinguishable for colorblind users.
@MainActor
public enum MenuBarIconRenderer {
    public static func statusImage(for indicator: MenuBarIndicator) -> NSImage {
        let size = NSSize(width: 22, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let symbolName: String
            let dotColor: NSColor

            switch indicator {
            case .green:
                symbolName = "person.fill.checkmark"
                dotColor = .systemGreen
            case .yellow:
                symbolName = "person.fill.questionmark"
                dotColor = .systemYellow
            case .red:
                symbolName = "lock.fill"
                dotColor = .systemRed
            case .gray:
                symbolName = "person.slash.fill"
                dotColor = .systemGray
            }

            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            {
                let tinted = symbol.tinted(with: indicator == .gray ? .secondaryLabelColor : .labelColor)
                let symbolSize = tinted.size
                let origin = NSPoint(
                    x: 1,
                    y: (rect.height - symbolSize.height) / 2.0
                )
                tinted.draw(in: NSRect(origin: origin, size: symbolSize))
            }

            let dotDiameter: CGFloat = 6.0
            let dotRect = NSRect(
                x: rect.maxX - dotDiameter - 1.0,
                y: 2.0,
                width: dotDiameter,
                height: dotDiameter
            )
            let dotPath = NSBezierPath(ovalIn: dotRect)
            dotColor.setFill()
            dotPath.fill()

            return true
        }
        image.isTemplate = false
        return image
    }

    public static func accessibilityLabel(for indicator: MenuBarIndicator) -> String {
        switch indicator {
        case .green: return "PresenceGuard: Person detected"
        case .yellow: return "PresenceGuard: Absence countdown active"
        case .red: return "PresenceGuard: Lock imminent"
        case .gray: return "PresenceGuard: Monitoring inactive"
        }
    }
}

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}
