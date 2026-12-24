// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "PingVelaMac", platforms: [.macOS(.v14)],
  dependencies: [.package(path: "../releases/PingVelaMacSDK")],
  targets: [
    .target(name: "MCPWire", path: "MCPWire"),
    .executableTarget(name: "PingVelaMCP", dependencies: ["MCPWire"], path: "MCPBridge"),
    .executableTarget(
      name: "PingVelaMac",
      dependencies: [
        "MCPWire",
        .product(name: "PingVela", package: "PingVelaMacSDK"),
        .product(name: "PingVelaTelegram", package: "PingVelaMacSDK"),
        .product(name: "PingVelaDirect", package: "PingVelaMacSDK"),
      ], path: "Sources"),
    .testTarget(name: "MacTests", dependencies: ["PingVelaMac", "MCPWire"], path: "Tests"),
  ])
