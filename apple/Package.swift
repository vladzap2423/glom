// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PingVela",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "PingVela", targets: ["PingVela"]), .library(name: "PingVelaTelegram", targets: ["PingVelaTelegram"])],
    targets: [
        .target(name: "PingVela"),
        .target(name: "PingVelaTelegram", dependencies: ["PingVela"]),
        .testTarget(name: "PingVelaTests", dependencies: ["PingVela", "PingVelaTelegram"])
    ]
)
