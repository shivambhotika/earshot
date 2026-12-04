// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentBridge",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AgentBridge",
            targets: ["AgentBridge"]
        )
    ],
    targets: [
        .target(
            name: "AgentBridge",
            linkerSettings: [
                .linkedFramework("Network"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .testTarget(
            name: "AgentBridgeTests",
            dependencies: ["AgentBridge"]
        )
    ]
)
