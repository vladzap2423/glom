#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
opts=(-sdk "$sdk" -target arm64-apple-ios15.0-simulator)
xcrun --sdk iphonesimulator swiftc "${opts[@]}" -parse-as-library -module-name Glom -emit-module -emit-module-path "$d/Glom.swiftmodule" -emit-library -static apple/Sources/Glom/*.swift -o "$d/libGlom.a"
xcrun --sdk iphonesimulator swiftc "${opts[@]}" -I "$d" -L "$d" -lGlom -F releases/GlomMobile.xcframework/ios-arm64*-simulator -framework GlomMobile -framework Security -framework CoreFoundation -framework SystemConfiguration -lresolv -parse-as-library apple/mobile/GlomMobileBinding.swift apple/mobile/Smoke.swift -o "$d/test"
xcrun simctl spawn "${PV_SIMULATOR:-booted}" "$d/test" "$@"
