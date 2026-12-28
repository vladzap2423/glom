// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "GlomMac", platforms: [.macOS(.v14)],
  dependencies: [.package(path: "../releases/GlomMacSDK")],
  targets: [
    .target(name: "MCPWire", path: "MCPWire"),
    .executableTarget(name: "GlomMCP", dependencies: ["MCPWire"], path: "MCPBridge"),
    .executableTarget(
      name: "GlomMac",
      dependencies: [
        "MCPWire",
        .product(name: "Glom", package: "GlomMacSDK"),
        .product(name: "GlomTelegram", package: "GlomMacSDK"),
        .product(name: "GlomDirect", package: "GlomMacSDK"),
      ], path: "Sources"),
    .testTarget(name: "MacTests", dependencies: ["GlomMac", "MCPWire"], path: "Tests"),
  ])
