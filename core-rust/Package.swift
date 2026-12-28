// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GlomStorage",
    platforms: [.macOS(.v12), .iOS(.v15)],
    products: [.library(name: "GlomStorage", targets: ["GlomStorage"])],
    targets: [
        .binaryTarget(name: "CGlomCore", path: "target/GlomCore.xcframework"),
        .target(
            name: "GlomStorage",
            dependencies: ["CGlomCore"],
            linkerSettings: [.linkedLibrary("iconv")]
        ),
        .testTarget(
            name: "GlomStorageTests",
            dependencies: ["GlomStorage"],
            path: "tests/GlomStorageTests"
        )
    ]
)
