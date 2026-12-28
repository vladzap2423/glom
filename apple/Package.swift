// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Glom",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "Glom", targets: ["Glom"]), .library(name: "GlomTelegram", targets: ["GlomTelegram"])],
    targets: [
        .target(name: "Glom"),
        .target(name: "GlomTelegram", dependencies: ["Glom"]),
        .testTarget(name: "GlomTests", dependencies: ["Glom", "GlomTelegram"])
    ]
)
