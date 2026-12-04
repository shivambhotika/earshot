// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PilotCLI",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PilotCLILib", targets: ["PilotCLILib"]),
        .executable(name: "pilot", targets: ["pilot"]),
    ],
    dependencies: [
        .package(path: "../AgentBridge"),
    ],
    targets: [
        .target(
            name: "PilotCLILib",
            dependencies: [
                .product(name: "AgentBridge", package: "AgentBridge"),
            ]
        ),
        .executableTarget(
            name: "pilot",
            dependencies: ["PilotCLILib"]
        ),
        .testTarget(
            name: "PilotCLITests",
            dependencies: ["PilotCLILib"]
        ),
    ]
)
