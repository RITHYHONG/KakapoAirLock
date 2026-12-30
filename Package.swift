// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PresenceGuard",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PresenceGuardCore",
            targets: ["PresenceGuardCore"]
        ),
        .executable(
            name: "PresenceGuard",
            targets: ["PresenceGuardApp"]
        )
    ],
    targets: [
        .target(
            name: "PresenceGuardCore",
            path: "Sources/PresenceGuardCore",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreML"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "PresenceGuardApp",
            dependencies: ["PresenceGuardCore"],
            path: "Sources/PresenceGuardApp"
        ),
        .testTarget(
            name: "PresenceGuardUnitTests",
            dependencies: ["PresenceGuardCore"],
            path: "Tests/PresenceGuardUnitTests"
        ),
        .testTarget(
            name: "PresenceGuardStateMachineTests",
            dependencies: ["PresenceGuardCore"],
            path: "Tests/PresenceGuardStateMachineTests"
        ),
        .testTarget(
            name: "PresenceGuardIntegrationTests",
            dependencies: ["PresenceGuardCore"],
            path: "Tests/PresenceGuardIntegrationTests"
        ),
        .testTarget(
            name: "PresenceGuardPerformanceTests",
            dependencies: ["PresenceGuardCore"],
            path: "Tests/PresenceGuardPerformanceTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
