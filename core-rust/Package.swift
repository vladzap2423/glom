// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PingVelaStorage",
    platforms: [.macOS(.v12), .iOS(.v15)],
    products: [.library(name: "PingVelaStorage", targets: ["PingVelaStorage"])],
    targets: [
        .binaryTarget(name: "CPingVelaCore", path: "target/PingVelaCore.xcframework"),
        .target(
            name: "PingVelaStorage",
            dependencies: ["CPingVelaCore"],
            linkerSettings: [.linkedLibrary("iconv")]
        ),
        .testTarget(
            name: "PingVelaStorageTests",
            dependencies: ["PingVelaStorage"],
            path: "tests/PingVelaStorageTests"
        )
    ]
)
