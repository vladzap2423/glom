#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
opts=(-sdk "$sdk" -target arm64-apple-ios15.0-simulator)
xcrun --sdk iphonesimulator swiftc "${opts[@]}" -parse-as-library -module-name PingVela -emit-module -emit-module-path "$d/PingVela.swiftmodule" -emit-library -static apple/Sources/PingVela/*.swift -o "$d/libPingVela.a"
xcrun --sdk iphonesimulator swiftc "${opts[@]}" -I "$d" -L "$d" -lPingVela -F releases/PingVelaMobile.xcframework/ios-arm64*-simulator -framework PingVelaMobile -framework Security -framework CoreFoundation -framework SystemConfiguration -lresolv -parse-as-library apple/mobile/PingVelaMobileBinding.swift apple/mobile/Smoke.swift -o "$d/test"
xcrun simctl spawn "${PV_SIMULATOR:-booted}" "$d/test" "$@"
