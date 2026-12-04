// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AudioEngine",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AudioEngine",
            targets: ["AudioEngine"]
        )
    ],
    targets: [
        .target(
            name: "AudioEngine",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("Speech")
            ]
        ),
        .testTarget(
            name: "AudioEngineTests",
            dependencies: ["AudioEngine"]
        )
    ]
)
