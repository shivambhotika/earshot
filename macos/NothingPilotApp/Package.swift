// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NothingPilotApp",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../NothingProtocol")
    ],
    targets: [
        .executableTarget(
            name: "NothingPilotApp",
            dependencies: [
                .product(name: "NothingProtocol", package: "NothingProtocol")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreBluetooth")
            ]
        )
    ]
)
