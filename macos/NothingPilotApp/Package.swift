// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NothingPilotApp",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../NothingProtocol"),
        .package(path: "../AgentBridge"),
        .package(path: "../AudioEngine")
    ],
    targets: [
        .executableTarget(
            name: "NothingPilotApp",
            dependencies: [
                .product(name: "NothingProtocol", package: "NothingProtocol"),
                .product(name: "AgentBridge", package: "AgentBridge"),
                .product(name: "AudioEngine", package: "AudioEngine")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("MediaPlayer")
            ]
        )
    ]
)
