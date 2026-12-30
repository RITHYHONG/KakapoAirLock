import Foundation
import ServiceManagement

public enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailableNotBundled

    public var displayText: String {
        switch self {
        case .enabled: return "Enabled"
        case .disabled: return "Disabled"
        case .requiresApproval: return "Requires Approval in System Settings"
        case .unavailableNotBundled: return "Available in Installed App Bundle"
        }
    }
}

public protocol LoginItemManaging: Sendable {
    func currentStatus() -> LoginItemStatus
    func setEnabled(_ enabled: Bool) throws -> LoginItemStatus
}

/// Manages Launch at Login natively through Apple's `SMAppService.mainApp` (macOS 13+).
public final class LoginItemManager: LoginItemManaging, Sendable {
    private let isBundledAppProvider: @Sendable () -> Bool

    public init(
        isBundledAppProvider: @escaping @Sendable () -> Bool = {
            Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        }
    ) {
        self.isBundledAppProvider = isBundledAppProvider
    }

    public func currentStatus() -> LoginItemStatus {
        guard isBundledAppProvider() else {
            return .unavailableNotBundled
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .disabled
        @unknown default:
            return .disabled
        }
    }

    public func setEnabled(_ enabled: Bool) throws -> LoginItemStatus {
        guard isBundledAppProvider() else {
            return .unavailableNotBundled
        }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        return currentStatus()
    }
}
