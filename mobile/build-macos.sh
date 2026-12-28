#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

output="$PWD/../releases/GlomMacSDK"
mkdir -p "$output/Sources/GlomDirect"
gomobile bind -target=macos -macosversion=13.0 -prefix=PV \
  -o "$output/GlomMobile.xcframework" ./bridge
cp -R ../apple/Sources/{Glom,GlomTelegram} "$output/Sources/"
../scripts/package-telegram-macos.sh "$output/Telegram"
cp ../apple/mobile/GlomMobileBinding.swift "$output/Sources/GlomDirect/"
cp ../apple/KEYS.md BACKUP.md CORE.md NOTICES.txt "$output/"
cp README-macos.md "$output/README.md"
cat > "$output/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Glom",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "Glom", targets: ["Glom"]),
        .library(name: "GlomTelegram", targets: ["GlomTelegram"]),
        .library(name: "GlomDirect", targets: ["GlomDirect"])
    ],
    targets: [
        .target(name: "Glom"),
        .target(name: "GlomTelegram", dependencies: ["Glom"]),
        .binaryTarget(name: "GlomMobile", path: "GlomMobile.xcframework"),
        .target(
            name: "GlomDirect",
            dependencies: ["Glom", "GlomMobile"],
            linkerSettings: [.linkedLibrary("resolv"), .linkedFramework("Security"), .linkedFramework("SystemConfiguration")]
        )
    ]
)
SWIFT
