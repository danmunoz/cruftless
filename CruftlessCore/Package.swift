// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CruftlessCore",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "CruftlessCore", targets: ["CruftlessCore"]),
        .library(name: "CruftlessFixtures", targets: ["CruftlessFixtures"]),
        .library(name: "CruftlessAgentProtocol", targets: ["CruftlessAgentProtocol"]),
        .library(name: "CruftlessAgentClient", targets: ["CruftlessAgentClient"]),
        .library(name: "CruftlessAgentServer", targets: ["CruftlessAgentServer"]),
        .library(name: "CruftlessAgentBridge", targets: ["CruftlessAgentBridge"])
    ],
    targets: [
        .target(
            name: "CruftlessCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CruftlessFixtures",
            dependencies: ["CruftlessCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CruftlessAgentProtocol",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CruftlessAgentClient",
            dependencies: ["CruftlessAgentProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CruftlessAgentServer",
            dependencies: ["CruftlessAgentProtocol"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "CruftlessAgentBridge",
            dependencies: [
                "CruftlessCore",
                "CruftlessAgentProtocol",
                "CruftlessAgentServer"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CruftlessAgentBridgeTests",
            dependencies: [
                "CruftlessAgentBridge",
                "CruftlessCore",
                "CruftlessAgentProtocol",
                "CruftlessAgentServer",
                "CruftlessAgentClient"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CruftlessAgentServerTests",
            dependencies: [
                "CruftlessAgentServer",
                "CruftlessAgentProtocol",
                "CruftlessAgentClient"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CruftlessAgentTests",
            dependencies: [
                "CruftlessAgentProtocol",
                "CruftlessAgentClient"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CruftlessCoreTests",
            dependencies: [
                "CruftlessCore",
                "CruftlessFixtures",
                "CruftlessAgentClient"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
