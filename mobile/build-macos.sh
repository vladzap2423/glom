#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

output="$PWD/../releases/PingVelaMacSDK"
mkdir -p "$output/Sources/PingVelaDirect"
gomobile bind -target=macos -macosversion=13.0 -prefix=PV \
  -o "$output/PingVelaMobile.xcframework" ./bridge
cp -R ../apple/Sources/{PingVela,PingVelaTelegram} "$output/Sources/"
../scripts/package-telegram-macos.sh "$output/Telegram"
cp ../apple/mobile/PingVelaMobileBinding.swift "$output/Sources/PingVelaDirect/"
cp ../apple/KEYS.md BACKUP.md CORE.md NOTICES.txt "$output/"
cp README-macos.md "$output/README.md"
cat > "$output/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PingVela",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PingVela", targets: ["PingVela"]),
        .library(name: "PingVelaTelegram", targets: ["PingVelaTelegram"]),
        .library(name: "PingVelaDirect", targets: ["PingVelaDirect"])
    ],
    targets: [
        .target(name: "PingVela"),
        .target(name: "PingVelaTelegram", dependencies: ["PingVela"]),
        .binaryTarget(name: "PingVelaMobile", path: "PingVelaMobile.xcframework"),
        .target(
            name: "PingVelaDirect",
            dependencies: ["PingVela", "PingVelaMobile"],
            linkerSettings: [.linkedLibrary("resolv"), .linkedFramework("Security"), .linkedFramework("SystemConfiguration")]
        )
    ]
)
SWIFT
