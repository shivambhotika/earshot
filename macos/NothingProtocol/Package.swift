// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NothingProtocol",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NothingProtocol",
            targets: ["NothingProtocol"]
        ),
        .executable(
            name: "nothing-cli",
            targets: ["NothingCLI"]
        )
    ],
    targets: [
        .target(
            name: "NothingProtocol",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreBluetooth")
            ]
        ),
        .executableTarget(
            name: "NothingCLI",
            dependencies: ["NothingProtocol"],
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/NothingCLI/Info.plist"
                ])
            ]
        ),
        .testTarget(
            name: "NothingProtocolTests",
            dependencies: ["NothingProtocol"]
        )
    ]
)
