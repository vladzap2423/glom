#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

artifact="$PWD/target/PingVelaCore.xcframework"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

build() (
    target="$1"
    sdk="$2"
    export SDKROOT="$(xcrun --sdk "$sdk" --show-sdk-path)"
    export IPHONEOS_DEPLOYMENT_TARGET=15.0
    export MACOSX_DEPLOYMENT_TARGET=12.0
    cargo build --offline --locked --release --target-dir target --target "$target"
)

build aarch64-apple-darwin macosx
build x86_64-apple-darwin macosx
build aarch64-apple-ios iphoneos
build aarch64-apple-ios-sim iphonesimulator
build x86_64-apple-ios iphonesimulator

xcrun lipo -create target/aarch64-apple-darwin/release/libpingvela_core.a \
  target/x86_64-apple-darwin/release/libpingvela_core.a -output "$work/libpingvela_core-macos.a"
xcrun lipo -create target/aarch64-apple-ios-sim/release/libpingvela_core.a \
  target/x86_64-apple-ios/release/libpingvela_core.a -output "$work/libpingvela_core-simulator.a"
xcodebuild -create-xcframework \
  -library "$work/libpingvela_core-macos.a" -headers include \
  -library target/aarch64-apple-ios/release/libpingvela_core.a -headers include \
  -library "$work/libpingvela_core-simulator.a" -headers include \
  -output "$work/PingVelaCore.xcframework"
rm -rf "$artifact"
mv "$work/PingVelaCore.xcframework" "$artifact"
